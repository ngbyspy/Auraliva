"""Python-only checks of the cloud flow; these do not build or run the iOS app."""

import hashlib
import io
import json
import os
from pathlib import Path
import plistlib
import re
import struct
import sys
import tempfile
import time
import unittest
from unittest.mock import patch
import zipfile

import ci

ROOT = Path(__file__).resolve().parents[1]
REVISION = '0123456789abcdef0123456789abcdef01234567'


def github_env(**values):
    # Windows can drop empty Git configuration values when patch.dict restores os.environ.
    return patch.object(os, 'environ', dict(os.environ, **values))


class BuildNumberTests(unittest.TestCase):
    def test_first_attempt(self):
        with github_env(GITHUB_RUN_NUMBER='42', GITHUB_RUN_ATTEMPT='1'):
            self.assertEqual(ci.build_number(), '42')

    def test_rebuild_does_not_overwrite_download(self):
        with github_env(GITHUB_RUN_NUMBER='42', GITHUB_RUN_ATTEMPT='2'):
            self.assertEqual(ci.build_number(), '42.2')

    def test_dev_comparison_build_uses_explicit_branch_number(self):
        for number in ('8.1', '9.1', '9.3', '10'):
            with github_env(GITHUB_REF_NAME='build/auraliva-dev-' + number,
                            GITHUB_RUN_NUMBER='17', GITHUB_RUN_ATTEMPT='1'):
                self.assertEqual(ci.build_number('dev'), number)
                self.assertEqual(ci.build_number('standard'), '17')
                info = dict(CFBundleIdentifier='com.spy.auraliva.dev', CFBundleShortVersionString='0.5.0',
                            CFBundleVersion=ci.build_number('dev'))
                self.assertEqual(ci.ipa_filename(info), f'Auraliva-Dev-0.5.0-build{number}.ipa')
            with github_env(GITHUB_REF_NAME='build/auraliva-dev-' + number,
                            GITHUB_RUN_NUMBER='17', GITHUB_RUN_ATTEMPT='2'):
                self.assertEqual(ci.build_number('dev'), number + '.2')
        with github_env(GITHUB_REF_NAME='feat/auraliva-0.5.0', GITHUB_RUN_NUMBER='12', GITHUB_RUN_ATTEMPT='1'):
            self.assertEqual(ci.build_number('dev'), '12')

    def test_invalid_numbers_rejected(self):
        for number, attempt in (('0', '1'), ('3', ''), ('', '1'), ('2', '1/a'), ('-1', '1')):
            with github_env(GITHUB_RUN_NUMBER=number, GITHUB_RUN_ATTEMPT=attempt):
                with self.assertRaises(ci.Failure):
                    ci.build_number()


class IPAPackagingTests(unittest.TestCase):
    def test_filenames_distinguish_channels_and_rebuilds(self):
        info = dict(CFBundleIdentifier='com.spy.auraliva', CFBundleShortVersionString='0.4.0',
                    CFBundleVersion='191')
        self.assertEqual(ci.ipa_filename(info), 'Auraliva-0.4.0-build191.ipa')
        info['CFBundleVersion'] = '192'
        self.assertEqual(ci.ipa_filename(info), 'Auraliva-0.4.0-build192.ipa')
        info['CFBundleIdentifier'] = 'com.spy.auraliva.dev'
        self.assertEqual(ci.ipa_filename(info), 'Auraliva-Dev-0.4.0-build192.ipa')

    def test_invalid_version_cannot_be_used_as_path(self):
        info = dict(CFBundleIdentifier='com.spy.auraliva', CFBundleShortVersionString='0.4.0',
                    CFBundleVersion='191')
        for key in ('CFBundleShortVersionString', 'CFBundleVersion'):
            with self.subTest(key=key), self.assertRaises(ci.Failure):
                ci.ipa_filename({**info, key: '../other'})

    def test_foreign_bundle_is_not_named_as_standard(self):
        with self.assertRaises(ci.Failure):
            ci.ipa_filename(dict(CFBundleIdentifier='example.app', CFBundleShortVersionString='0.4.0',
                                CFBundleVersion='1'))

    def package(self, channel, identifier, icon, prefix, *, player_resources=None, omit_notice=None, **overrides):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            (root / 'LICENSE').write_text('original license')
            (root / 'project.yml').write_text("MARKETING_VERSION: '0.4.0'\n")
            product = root / 'build/device/Build/Products/Release-iphoneos/Auraliva.app'
            product.mkdir(parents=True)
            info = dict(CFBundleIdentifier=identifier, CFBundleSupportedPlatforms=['iPhoneOS'],
                        UIBackgroundModes=['audio'], UIDeviceFamily=[1, 2],
                        CFBundleIcons={'CFBundlePrimaryIcon': {'CFBundleIconName': icon}},
                        DTSDKName='iphoneos27.1', DTXcode='2710', MinimumOSVersion='27.0',
                        CFBundleShortVersionString='0.4.0', CFBundleVersion='180.1',
                        CFBundleExecutable='Auraliva', CFBundleDisplayName='Auraliva',
                        CADisableMinimumFrameDurationOnPhone=True)
            info.update(overrides)
            (product / 'Info.plist').write_bytes(plistlib.dumps(info))
            (product / 'Auraliva').write_bytes(b'fixture executable')
            if player_resources is None:
                player_resources = True
            if player_resources:
                for notice in ci.PLAYER_NOTICES - {omit_notice}:
                    (product / notice).write_text('fixture')
            commands = []

            def fake_run(command, **kwargs):
                commands.append(command)
                if command[0] == 'xcodebuild':
                    for key, value in (('-project', 'Auraliva.xcodeproj'), ('-scheme', 'Auraliva'),
                                       ('-configuration', 'Release'), ('-sdk', 'iphoneos')):
                        self.assertEqual(command[command.index(key) + 1], value)
                    self.assertIn('CODE_SIGNING_ALLOWED=NO', command)
                    self.assertIn(f'AURALIVA_APP_BUNDLE_IDENTIFIER={identifier}', command)
                    self.assertIn(f'AURALIVA_APPICON_NAME={icon}', command)
                    self.assertNotIn('PRODUCT_BUNDLE_IDENTIFIER=', command)
                    self.assertNotIn('ASSETCATALOG_COMPILER_APPICON_NAME=', command)
                    self.assertIn('CURRENT_PROJECT_VERSION=180.1', command)
                    self.assertEqual(ci.DIAGNOSTICS in command, channel == 'dev')
                elif command[0] == 'ditto':
                    payload = Path(command[-2])
                    with zipfile.ZipFile(command[-1], 'w') as archive:
                        for path in (payload / 'Auraliva.app').iterdir():
                            archive.write(path, path.relative_to(payload.parent))

            with patch.object(ci, 'ROOT', root), patch.object(ci, 'run', side_effect=fake_run), \
                    patch.object(ci, 'git', return_value=REVISION):
                ipa, packaged = ci.build_ipa('180.1', channel)
            if omit_notice:
                self.fail(f'Packaging succeeded without {omit_notice}')
            self.assertEqual(packaged, info)
            self.assertEqual([cmd[0] for cmd in commands], ['xcodebuild', 'lipo', 'ditto'])
            self.assertIn('arm64', commands[1])
            self.assertEqual(ipa.name, f'{prefix}-0.4.0-build180.1.ipa')
            with zipfile.ZipFile(ipa) as archive:
                self.assertEqual(archive.read('Payload/Auraliva.app/Auraliva'), b'fixture executable')
                self.assertEqual(archive.read('Payload/Auraliva.app/LICENSE.txt'), b'original license')
                sources = archive.read('Payload/Auraliva.app/SOURCE.txt').decode('utf8')
                self.assertIn(f'https://github.com/ngbyspy/Auraliva/tree/{REVISION}', sources)
                self.assertIn(f'/blob/{REVISION}/docs/source.md', sources)
            digest = hashlib.sha256(ipa.read_bytes()).hexdigest()
            self.assertEqual((root / 'dist/SHA256SUMS.txt').read_text(), f'{digest}  {ipa.name}\n')

    def test_standard_release(self):
        self.package('standard', 'com.spy.auraliva', 'AppIcon', 'Auraliva')

    def test_dev_release(self):
        self.package('dev', 'com.spy.auraliva.dev', 'AppIconDev', 'Auraliva-Dev')

    def test_either_missing_popup_license_blocks_both_channels(self):
        for channel, (identifier, icon) in ci.CHANNELS.items():
            for name in ('LNPopupUI-LICENSE.txt', 'LNPopupController-LICENSE.txt'):
                with self.subTest(channel=channel, name=name), self.assertRaisesRegex(ci.Failure, name):
                    prefix = 'Auraliva-Dev' if channel == 'dev' else 'Auraliva'
                    self.package(channel, identifier, icon, prefix, omit_notice=name)

    def test_frontam_notices_are_required_for_both_channels(self):
        for channel, identifier, icon, prefix in [
            ('standard', 'com.spy.auraliva', 'AppIcon', 'Auraliva'),
            ('dev', 'com.spy.auraliva.dev', 'AppIconDev', 'Auraliva-Dev'),
        ]:
            with self.subTest(channel=channel):
                with self.assertRaisesRegex(ci.Failure, '缺少 FrontAM'):
                    self.package(channel, identifier, icon, prefix, player_resources=False)
                self.package(channel, identifier, icon, prefix, player_resources=True)

    def test_reject_wrong_product_metadata(self):
        for change in [dict(CFBundleIdentifier='com.spy.auraliva.dev'), dict(CFBundleDisplayName='Other'),
                       dict(CFBundleIcons={'CFBundlePrimaryIcon': {'CFBundleIconName': 'AppIconDev'}}),
                       dict(UIDeviceFamily=[1]), dict(MinimumOSVersion='17.0'), dict(DTSDKName='iphoneos26.5'),
                       dict(DTXcode='2660'), dict(CFBundleVersion='1'), dict(CFBundleShortVersionString='0.1.0')]:
            with self.subTest(change=change), self.assertRaises(ci.Failure):
                self.package('standard', 'com.spy.auraliva', 'AppIcon', 'Auraliva', **change)


class ProjectTests(unittest.TestCase):
    def test_frontam_owns_popup_motion_and_artwork(self):
        spec = (ROOT / 'project.frontam.yml').read_text(encoding='utf8')
        manifest = (ci.frontam.CONFIG / 'Package.swift').read_text(encoding='utf8')
        self.assertIn('$(inherited) -ObjC', spec)
        for product in ('FrontAMCore', 'FrontAMPlayer', 'FrontAMPopup', 'FrontAMNavigation'):
            self.assertIn('product: ' + product, spec)
            self.assertIn(f'.library(name: "{product}"', manifest)
        for target in ('LNPopupController-ObjC', 'LNPopupController-SwiftPrivate', 'LNPopupController', 'LNPopupUI'):
            self.assertIn(f'name: "{target}"', manifest)
        melisma = 'a8313e30cb41cde2d37487edbbe121c6defaf6fc'
        self.assertIn('MelismaKit:', spec)
        self.assertIn('product: MelismaFormats', spec)
        self.assertIn('revision: ' + melisma, spec)
        self.assertIn(f'revision: "{melisma}"', manifest)

        tabs = (ROOT / 'App/LibraryView.swift').read_text(encoding='utf8')
        popup = tabs.split('if usesFrontPlayer {', 1)[1].split('} else {', 1)[0]
        self.assertIn('.tabBarMinimizeBehavior(.onScrollDown)', popup)
        self.assertIn('FrontPlayerHost(', popup)
        self.assertNotIn('tabViewBottomAccessory', popup)
        self.assertRegex(tabs, r'if !usesFrontPlayer \{\s*PlayerPresentation\(')
        host = (ROOT / 'App/FrontPlayback.swift').read_text(encoding='utf8')
        for call in ('FrontAMPlayerPopup(', 'FullScreenPlayerView(', 'FrontAMPopupArtworkTransition()',
                     r'.environment(\.scenePhase, phase)', 'isActive: active', '.environment(session.player)'):
            self.assertIn(call, host)
        for path in ('FrontPlayback', 'PlayerCardTransition', 'PlayerPresentation', 'LibraryView'):
            source = (ROOT / f'App/{path}.swift').read_text(encoding='utf8')
            self.assertNotRegex(source, 'PlayerMorph|FrontArtworkTarget|artworkInFlight|MiniCoverLayout')

    def test_frontam_keeps_player_star_and_exposes_independent_pin_actions(self):
        self.assertNotIn('player-star.patch', ci.frontam.PATCHES)
        self.assertEqual(ci.frontam.PATCHES['pin-menu.patch'], {
            'Sources/FrontAMPlayer/Shared/PlayerActions.swift',
            'Sources/FrontAMPlayer/NowPlaying/NowPlayingQueuePage.swift',
        })
        diff = (ci.frontam.CONFIG / 'pin-menu.patch').read_text(encoding='utf8')
        self.assertIn('actions.isPinned(track.id)', diff)
        self.assertIn('actions.togglePin(track.id)', diff)
        self.assertIn('FavoriteMark(isFavorite: actions.isFavorite(song)', diff)
        for name in ci.frontam.PATCHES:
            patch_text = (ci.frontam.CONFIG / name).read_text(encoding='utf8')
            self.assertNotIn('-            Button { actions.toggleFavorite(track) }', patch_text)
            self.assertNotIn('-            ).preparingFeedback(actions.prepareFavoriteFeedback))', patch_text)
        bridge = (ROOT / 'App/FrontPlayback.swift').read_text(encoding='utf8')
        self.assertIn('favorites = Set(library.favoriteSongIDs)', bridge)
        self.assertIn('source.favorites.contains(uuid)', bridge)
        self.assertIn('source.pins.contains(uuid)', bridge)
        self.assertIn('library.toggleFavorite(item)', bridge)
        self.assertIn('library.togglePin(item)', bridge)

    def test_frontam_song_controls_stage_only_the_original_mark_and_menu(self):
        with tempfile.TemporaryDirectory() as temp:
            root = Path(temp)
            source = root / 'Sources/FrontAMPages/Library'
            target = root / 'Sources/FrontAMCore'
            source.mkdir(parents=True)
            target.mkdir(parents=True)
            mark = 'public struct FavoriteMark: View { Image(systemName: "star.fill") }\n'
            items = 'public struct LibraryMenuItem: Identifiable {}\npublic typealias LibraryMenuSections = [[LibraryMenuItem]]\n'
            menu = 'public struct LibraryMenuContents: View { ControlGroup { } }\n'
            (source / 'LibraryComponents.swift').write_text('skip\n' + mark + 'public struct TitleSection<T>', encoding='utf8')
            (source / 'CollectionMenu.swift').write_text(
                items + 'public func libraryQueueMenuItems(skip)\n' + menu + 'private func favoriteItem(skip)', encoding='utf8')
            ci.frontam.stage_song_controls(root, root)
            self.assertEqual((target / 'LibrarySongControls.swift').read_text(encoding='utf8'),
                             'import SwiftUI\nimport UIKit\n\n' + mark + items + menu)

    def test_frontam_lossless_icon_patch(self):
        path = 'Sources/FrontAMPlayer/NowPlaying/NowPlayingAudioQuality.swift'
        self.assertEqual(ci.frontam.PATCHES['lossless-icon.patch'], {path})
        diff = (ci.frontam.CONFIG / 'lossless-icon.patch').read_text(encoding='utf8')
        for prefix in ('--- a/', '+++ b/'):
            self.assertCountEqual([line[len(prefix):] for line in diff.splitlines()
                                   if line.startswith(prefix)], [path])
        self.assertIn('+private struct PlayerQualityIcon: View', diff)
        self.assertIn('+            Image("LosslessMark", bundle: .module)', diff)
        self.assertIn('+                .foregroundStyle(LinearGradient', diff)
        self.assertNotIn('lossless()', diff)
        self.assertNotIn('strokedPath', diff)
        catalog = ci.frontam.CONFIG / 'FrontAMMedia.xcassets'
        imageset = catalog / 'LosslessMark.imageset'
        self.assertEqual(json.loads((catalog / 'Contents.json').read_text(encoding='utf8'))['info']['author'], 'xcode')
        contents = json.loads((imageset / 'Contents.json').read_text(encoding='utf8'))
        self.assertEqual(contents['properties']['template-rendering-intent'], 'template')
        expected = {'1x': (94, 60), '2x': (188, 120), '3x': (282, 180)}
        for entry in contents['images']:
            data = (imageset / entry['filename']).read_bytes()
            self.assertTrue(data.startswith(b'\x89PNG\r\n\x1a\n'))
            self.assertEqual(struct.unpack('>II', data[16:24]), expected[entry['scale']])
        setup = (ROOT / 'tools/frontam.py').read_text(encoding='utf8')
        self.assertIn("CONFIG / 'FrontAMMedia.xcassets'", setup)

    def test_frontam_dolby_icon_patch(self):
        paths = {
            'Sources/FrontAMPlayer/Shared/PlayerActions.swift',
            'Sources/FrontAMPlayer/NowPlaying/NowPlayingAudioQuality.swift',
        }
        self.assertEqual(ci.frontam.PATCHES['dolby-icon.patch'], paths)
        patch_order = list(ci.frontam.PATCHES)
        self.assertLess(patch_order.index('lossless-icon.patch'),
                        patch_order.index('dolby-icon.patch'))
        diff = (ci.frontam.CONFIG / 'dolby-icon.patch').read_text(encoding='utf8')
        for prefix in ('--- a/', '+++ b/'):
            self.assertCountEqual([line[len(prefix):] for line in diff.splitlines()
                                   if line.startswith(prefix)], paths)
        self.assertIn('+        case standard, high, lossless, hiRes, localFile, dolby', diff)
        self.assertIn('+        case .lossless, .dolby: bars(', diff)
        self.assertIn('+        case .dolby:', diff)
        self.assertIn('+            Image("DolbyMark", bundle: .module)', diff)
        imageset = ci.frontam.CONFIG / 'FrontAMMedia.xcassets' / 'DolbyMark.imageset'
        contents = json.loads((imageset / 'Contents.json').read_text(encoding='utf8'))
        self.assertEqual(contents['properties']['template-rendering-intent'], 'template')
        expected = {'1x': (80, 60), '2x': (160, 120), '3x': (240, 180)}
        for entry in contents['images']:
            data = (imageset / entry['filename']).read_bytes()
            self.assertTrue(data.startswith(b'\x89PNG\r\n\x1a\n'))
            self.assertEqual(struct.unpack('>II', data[16:24]), expected[entry['scale']])
        playback = (ROOT / 'App/FrontPlayback.swift').read_text(encoding='utf8')
        self.assertIn('kind: .dolby', playback)

    def test_frontam_quality_versions_patch(self):
        paths = {
            'Sources/FrontAMPlayer/Shared/PlayerActions.swift',
            'Sources/FrontAMPlayer/NowPlaying/NowPlayingAudioQuality.swift',
            'Sources/FrontAMPlayer/NowPlaying/NowPlayingControls.swift',
        }
        self.assertEqual(ci.frontam.PATCHES['quality-versions.patch'], paths)
        patch_order = list(ci.frontam.PATCHES)
        self.assertLess(patch_order.index('dolby-icon.patch'),
                        patch_order.index('quality-versions.patch'))
        diff = (ci.frontam.CONFIG / 'quality-versions.patch').read_text(encoding='utf8')
        for prefix in ('--- a/', '+++ b/'):
            self.assertCountEqual([line[len(prefix):] for line in diff.splitlines()
                                   if line.startswith(prefix)], paths)
        for text in ('+    public struct Version:', '+    public var versions:',
                     '+    public func selectAudioQualityVersion', 'selectVersion:',
                     '+                        ForEach(qualityVersions)',
                     '+                        readQuality: { [actions, song] in actions.audioQuality(for: song) }',
                     '+        let quality = self.quality()',
                     '-        .onChange(of: player?.currentTrackTransitionKey)',
                     '+        .onChange(of: player?.currentTrack?.id)'):
            self.assertIn(text, diff)
        for path in ('en', 'zh-Hans'):
            strings = (ROOT / f'App/{path}.lproj/Localizable.strings').read_text(encoding='utf8')
            self.assertIn('"版本" = ', strings)

    def test_frontam_lossless_badge_symbol_patch(self):
        path = 'Sources/FrontAMPlayer/NowPlaying/NowPlayingAudioQuality.swift'
        self.assertEqual(ci.frontam.PATCHES['lossless-badge-symbol.patch'], {path})
        order = list(ci.frontam.PATCHES)
        self.assertLess(order.index('quality-versions.patch'), order.index('lossless-badge-symbol.patch'))
        diff = (ci.frontam.CONFIG / 'lossless-badge-symbol.patch').read_text(encoding='utf8')
        for prefix in ('--- a/', '+++ b/'):
            self.assertCountEqual([line[len(prefix):] for line in diff.splitlines()
                                   if line.startswith(prefix)], [path])
        for text in ('+private struct PlayerQualityBadgeIcon: View',
                     '+            Image(_internalSystemName: "apple.music.lossless")',
                     '+                .fontWeight(.semibold)',
                     '+            PlayerQualityBadgeIcon(kind: quality.kind)'):
            self.assertIn(text, diff)
        self.assertNotIn('LosslessBadgeMark', diff)
        self.assertNotIn('playerLosslessBadgeStyle', diff)
        catalog = ci.frontam.CONFIG / 'FrontAMMedia.xcassets'
        for name in ('LosslessBadgeMarkA', 'LosslessBadgeMarkB'):
            self.assertFalse((catalog / f'{name}.imageset').exists())
        settings = (ROOT / 'App/SettingsView.swift').read_text(encoding='utf8')
        for text in ('LosslessBadgeSettingsSection', 'PlayerLosslessBadgeStyle',
                     'losslessBadgeStyle', '音质小图标', 'Lossless 小图标'):
            self.assertNotIn(text, settings)
        playback = (ROOT / 'App/FrontPlayback.swift').read_text(encoding='utf8')
        for text in ('LosslessBadgePreference', 'playerLosslessBadgeStyle'):
            self.assertNotIn(text, playback)
        for language in ('en', 'zh-Hans'):
            strings = (ROOT / f'App/{language}.lproj/Localizable.strings').read_text(encoding='utf8')
            for key in ('音质小图标', 'Lossless 小图标', 'A · 官方线条', 'B · 略加粗'):
                self.assertNotIn(f'"{key}" = ', strings)

    def test_front_lyrics_use_melisma_formats(self):
        source = (ROOT / 'App/FrontLyrics.swift').read_text(encoding='utf8')
        self.assertIn('import MelismaFormats', source)
        self.assertIn('LyricsParser', source)
        self.assertIn('PlayerLyricWord', source)
        playback = (ROOT / 'App/FrontPlayback.swift').read_text(encoding='utf8')
        self.assertIn('FrontLyrics.parse', playback)

    def test_frontam_notice_tracks_melisma_release(self):
        sample = "\n".join([
            "| MelismaKit (`MelismaControls`) | [kmgcc/melismakit](https://github.com/kmgcc/melismakit/tree/789f87a938ec155f43f879278bd81441ac66d8bc), 1.2.0, AGPL-3.0-only |",
            "`FrontAMPlayer` and `FrontAMPopup` depend on the `MelismaControls` product of `MelismaKit` 1.2.0 (`AGPL-3.0-only`).",
            "## MelismaKit (MelismaControls)",
            "Upstream notice from `MelismaKit`:",
        ])
        updated = ci.frontam.update_melisma_notice(sample)
        self.assertNotIn('789f87a938ec155f43f879278bd81441ac66d8bc', updated)
        self.assertNotIn('MelismaKit` 1.2.0', updated)
        self.assertNotIn('1.2.0, AGPL-3.0-only', updated)
        self.assertIn('a8313e30cb41cde2d37487edbbe121c6defaf6fc', updated)
        self.assertIn('MelismaFormats', updated)
        self.assertIn('Auraliva also links', updated)
        with self.assertRaises(ValueError):
            ci.frontam.update_melisma_notice('missing')

    def test_frontam_patch_is_limited_to_approved_local_behaviors(self):
        diff = (ci.frontam.CONFIG / 'player.patch').read_text(encoding='utf8')
        paths = {'Sources/FrontAMPlayer/' + file for file in (
            'NowPlaying/NowPlayingAirPlayButton.swift', 'NowPlaying/NowPlayingLyricsPage.swift',
            'NowPlaying/NowPlayingQueuePage.swift', 'Shared/PlayerContracts.swift')}
        self.assertEqual(ci.frontam.LOCAL_ADAPTATIONS, paths)
        for prefix in ('--- a/', '+++ b/'):
            self.assertCountEqual([line[len(prefix):] for line in diff.splitlines() if line.startswith(prefix)], paths)
        self.assertIn('-        bluetoothReader.identify(', diff)
        self.assertIn('player.playLyric(trackID:', diff)
        self.assertEqual(diff.count('action: player.toggleCrossfade'), 2)
        self.assertEqual(diff.count('action: player.toggleAutomaticContinuation'), 2)

    def test_dev_player_settings_section_uses_valid_footer_overload(self):
        # A titled Section with an extra footer produced a type-check timeout
        # in the original SourcesView. This simple toggle has no nested closures.
        source = (ROOT / 'App/SettingsView.swift').read_text(encoding='utf-8')
        self.assertIn('@AppStorage("frontPlayerEnabled")', source)
        self.assertNotRegex(source, r'Section\("[^"\n]+"\)\s*\{[^{}]*\}\s*footer\s*:')

    def test_primary_app_icons_are_opaque_rgb(self):
        icons = []
        for _, name in ci.CHANNELS.values():
            base = ROOT / 'App/Assets.xcassets' / (name + '.appiconset')
            spec = json.loads((base / 'Contents.json').read_text())
            self.assertEqual(spec['images'], [dict(idiom='universal', platform='ios', size='1024x1024',
                                                   filename=name + '.png')])
            data = (base / (name + '.png')).read_bytes()
            self.assertTrue(data.startswith(b'\x89PNG\r\n\x1a\n\x00\x00\x00\rIHDR'))
            self.assertEqual(struct.unpack('>IIBB', data[16:26]), (1024, 1024, 8, 2))
            offset = 8
            while offset < len(data):
                length, kind = struct.unpack('>I4s', data[offset:offset + 8])
                self.assertNotEqual(kind, b'tRNS')
                offset += length + 12
            icons.append(data)
        self.assertNotEqual(*icons)

    def test_default_identity_and_localized_name(self):
        project = (ROOT / 'project.yml').read_text()
        self.assertTrue(project.startswith('name: Auraliva\n'))
        self.assertIn("iOS: '27.0'", project)
        for value in ['AURALIVA_APP_BUNDLE_IDENTIFIER: com.spy.auraliva',
                      'PRODUCT_BUNDLE_IDENTIFIER: $(AURALIVA_APP_BUNDLE_IDENTIFIER)',
                      'AURALIVA_APPICON_NAME: AppIcon',
                      'ASSETCATALOG_COMPILER_APPICON_NAME: $(AURALIVA_APPICON_NAME)',
                      'INFOPLIST_KEY_CFBundleDisplayName: Auraliva', 'CFBundleDisplayName: Auraliva',
                      'CFBundleVersion: $(CURRENT_PROJECT_VERSION)', 'CFBundleShortVersionString: $(MARKETING_VERSION)']:
            self.assertIn(value, [line.strip() for line in project.splitlines()])
        self.assertIn('CFBundleDisplayName = "Auraliva";', (ROOT / 'App/zh-Hans.lproj/InfoPlist.strings').read_text())

    def test_generated_scheme_and_test_modules_match(self):
        spec = (ROOT / 'project.yml').read_text()
        self.assertIn('schemes:\n  Auraliva:', spec)
        for target in ('Auraliva', 'AuralivaTests', 'AuralivaUITests'):
            self.assertIn(f'\n  {target}:\n', spec)
            self.assertIn(f'\n        {target}:', spec)
        self.assertIn('struct AuralivaApp: App', (ROOT / 'App/AuralivaApp.swift').read_text())
        for path in (ROOT / 'Tests').glob('*.swift'):
            if '@testable import' in path.read_text():
                self.assertIn('@testable import Auraliva', path.read_text(), path)

    def test_frontam_inherits_single_target_build_and_test_actions(self):
        front = (ROOT / 'project.frontam.yml').read_text()
        self.assertIn('include:\n  - project.yml', front)
        self.assertNotIn('\nschemes:', front)
        spec = (ROOT / 'project.yml').read_text().split('\nschemes:\n', 1)[1]
        schemes = dict(re.findall(r'^  ([\w-]+):\n((?:^    .*\n?)+)', spec, re.M))
        for scheme, targets in [('Auraliva-Unit', ['AuralivaTests']), ('Auraliva-UI', ['AuralivaUITests']),
                                ('Auraliva', ['AuralivaTests', 'AuralivaUITests'])]:
            with self.subTest(scheme=scheme):
                self.assertIn(scheme, schemes)
                build, test = schemes[scheme].split('    test:\n')
                self.assertEqual(re.findall(r'^        (\w+): ', build, re.M), ['Auraliva', *targets])
                self.assertEqual(re.findall(r'^        - (\w+)$', test, re.M), targets)
                self.assertIn('"-auralivaLanguage zh-Hans": true', test)


class ExecutionTests(unittest.TestCase):
    def test_timeout_stops_a_silent_process_before_it_can_finish(self):
        with tempfile.TemporaryDirectory() as folder, patch.object(ci.sys, 'stdout', io.StringIO()):
            marker = Path(folder) / 'finished'
            command = [sys.executable, '-c',
                       'import pathlib, sys, time; time.sleep(2); pathlib.Path(sys.argv[1]).touch()', str(marker)]
            started = time.monotonic()
            with self.assertRaisesRegex(ci.Failure, '超过'):
                ci.run(command, timeout=0.3)
            self.assertLess(time.monotonic() - started, 2)
            self.assertFalse(marker.exists())

    def test_timeout_drains_unterminated_output_and_preserves_the_log(self):
        with tempfile.TemporaryDirectory() as folder, patch.object(ci.sys, 'stdout', io.StringIO()) as output:
            log = Path(folder) / 'test.log'
            command = [sys.executable, '-c',
                       'import time; print("compiling", end="", flush=True); time.sleep(3); print("too late")']
            with self.assertRaisesRegex(ci.Failure, '超过'):
                ci.run(command, log=log, timeout=1)
            self.assertEqual(log.read_text(), 'compiling')
            self.assertTrue(output.getvalue().endswith('compiling'))

    def test_macos_deadline_kills_only_the_new_group_even_after_output_closes(self):
        with (patch.object(ci, 'os') as platform, patch.object(ci, 'signal') as signals,
              patch.object(ci.subprocess, 'Popen') as spawn, patch.object(ci.threading, 'Timer') as timer,
              patch.object(ci.sys, 'stdout', io.StringIO())):
            platform.name = 'posix'
            process = spawn.return_value.__enter__.return_value
            process.stdout = []
            # Simulate expiry during wait(), after EOF and without a real signal.
            process.wait.side_effect = lambda: timer.call_args.args[1]()
            with self.assertRaisesRegex(ci.Failure, 'xcodebuild 超过 24 分钟时限'):
                ci.run(['xcodebuild', 'test'], timeout=1440)
            self.assertTrue(spawn.call_args.kwargs['start_new_session'])
            platform.killpg.assert_called_once_with(process.pid, signals.SIGKILL)
            timer.return_value.join.assert_called_once()

    def test_logged_commands_keep_exit_status_and_stderr(self):
        with tempfile.TemporaryDirectory() as folder, patch.object(ci.sys, 'stdout', io.StringIO()):
            log = Path(folder) / 'test.log'
            ci.run([sys.executable, '-c', 'print("ok")'], log=log, timeout=5)
            self.assertEqual(log.read_text(), 'ok\n')
            with self.assertRaisesRegex(ci.Failure, '退出码 7'):
                ci.run([sys.executable, '-c', 'import sys; print("failed", file=sys.stderr); sys.exit(7)'],
                       log=log, timeout=5)
            self.assertEqual(log.read_text(), 'failed\n')

    def test_xcodebuild_gets_a_chance_to_finalize_results_but_timeout_still_fails(self):
        with (patch.object(ci, 'os') as platform, patch.object(ci, 'signal') as signals,
              patch.object(ci.subprocess, 'Popen') as spawn, patch.object(ci.threading, 'Timer') as timer,
              patch.object(ci.sys, 'stdout', io.StringIO()), patch.object(ci.sys, 'stderr', io.StringIO()) as log):
            platform.name = 'posix'
            process = spawn.return_value.__enter__.return_value
            process.stdout = []

            def wait():
                timer.call_args.args[1]()
                process.send_signal.assert_called_once_with(signals.SIGINT)
                platform.killpg.assert_not_called()
                self.assertEqual(timer.call_args.args[0], 15)
                timer.call_args.args[1]()
                return 0

            process.wait.side_effect = wait
            with self.assertRaisesRegex(ci.Failure, '超过'):
                ci.run(['xcodebuild', 'test'], timeout=60, interrupt_grace=15)
            platform.killpg.assert_called_once_with(process.pid, signals.SIGKILL)
            self.assertIn('已达到 60 秒时限', log.getvalue())

    def test_home_batch_allows_cold_build_and_requires_passing_summary(self):
        with (patch.object(ci, 'prepare', return_value='sim'), patch.object(ci, 'run') as run,
              patch.object(ci.subprocess, 'check_output') as output, patch.object(ci, 'git', return_value=REVISION),
              tempfile.TemporaryDirectory() as folder, patch.object(ci, 'ROOT', Path(folder))):
            plan = ci.make_plan(only=['AuralivaTests/HomeTests'])
            output.return_value = '{"passedTests": 8, "failedTests": 0}'
            proof = ci.execute(plan)
            run.assert_called_once()
            command = run.call_args.args[0]
            self.assertEqual(command[:2], ['xcodebuild', 'test'])
            self.assertEqual(command[command.index('-scheme') + 1], 'Auraliva-Unit')
            self.assertEqual(run.call_args.kwargs['interrupt_grace'], 15)
            self.assertEqual([arg for arg in command if arg.startswith('-only-testing:')],
                             ['-only-testing:AuralivaTests/HomeTests'])
            self.assertEqual(run.call_args.kwargs['timeout'], 24 * 60)
            self.assertEqual((proof['unit_passed'], proof['ui_passed']), (8, 0))
            output.assert_called_once_with(['xcrun', 'xcresulttool', 'get', 'test-results', 'summary',
                                            '--path', str(ci.ROOT / 'TestResults.xcresult')], text=True, timeout=30)
            for passed, failed in [(0, 0), (7, 1)]:
                output.return_value = json.dumps(dict(passedTests=passed, failedTests=failed))
                with self.assertRaises(ci.Failure):
                    ci.execute(plan)
            output.reset_mock()
            run.side_effect = ci.Failure('timeout')
            with self.assertRaisesRegex(ci.Failure, 'timeout'):
                ci.execute(plan)
            output.assert_not_called()

    def test_slow_preparation_cannot_use_the_upload_window(self):
        with (patch.object(ci, 'prepare', return_value='sim'), patch.object(ci, 'run') as run,
              patch.object(ci, 'passed_count', return_value=8), patch.object(ci, 'git', return_value=REVISION),
              tempfile.TemporaryDirectory() as folder, patch.object(ci, 'ROOT', Path(folder)),
              patch.object(ci.time, 'monotonic', side_effect=[0, 6 * 60, 0, 28 * 60])):
            plan = ci.make_plan(only=['AuralivaTests/HomeTests'])
            ci.execute(plan)
            self.assertEqual(run.call_args.kwargs['timeout'], 22 * 60)
            with self.assertRaises(ci.Failure):
                ci.execute(plan)
            run.assert_called_once()

    def test_ui_batch_uses_ui_scheme_and_full_keeps_original_scheme(self):
        with (patch.object(ci, 'prepare', return_value='sim'), patch.object(ci, 'run') as run,
              patch.object(ci, 'app_log'), patch.object(ci, 'passed_count', return_value=1),
              patch.object(ci, 'git', return_value=REVISION), tempfile.TemporaryDirectory() as folder,
              patch.object(ci, 'ROOT', Path(folder)), patch.object(ci, 'SCREENSHOTS', ())):
            selector = 'AuralivaUITests/HomeInteractionTests/testEmptyHomeHasImportAndNoPlayer'
            ci.execute(ci.make_plan(only=[selector]))
            run.assert_called_once()
            command = run.call_args.args[0]
            self.assertEqual(command[command.index('-scheme') + 1], 'Auraliva-UI')
            self.assertIn('-only-testing:' + selector, command)
            run.reset_mock()
            ci.execute(ci.make_plan(full=True))
            self.assertEqual(run.call_count, 2)
            for invocation in run.call_args_list:
                command = invocation.args[0]
                self.assertEqual(command[command.index('-scheme') + 1], 'Auraliva')

    def test_frontam_is_staged_for_every_build(self):
        with patch.object(ci.frontam, "prepare") as stage, \
                patch.object(ci.subprocess, "check_output", return_value="Xcode 27.0"), \
                patch.object(ci.shutil, "which", return_value="xcodegen"), patch.object(ci, "run") as run:
            ci.prepare(simulator=False)
            stage.assert_called_once_with(ci.ROOT)
            run.assert_called_once_with(["xcodegen", "generate", "--spec", "project.frontam.yml"])

    def test_simulator_boot_and_readiness_share_one_bounded_command(self):
        devices = {'devices': {'iOS-27-0': [{'name': 'iPhone 17', 'udid': 'test-phone'}]}}
        with (patch.object(ci.frontam, 'prepare'), patch.object(ci.shutil, 'which', return_value='xcodegen'),
              patch.object(ci.subprocess, 'check_output', side_effect=['Xcode 27.1', json.dumps(devices)]),
              patch.object(ci.subprocess, 'run') as direct, patch.object(ci, 'run') as run,
              patch.object(ci.sys, 'stdout', io.StringIO())):
            self.assertEqual(ci.prepare(), 'test-phone')
            direct.assert_not_called()
            run.assert_called_with(['xcrun', 'simctl', 'bootstatus', 'test-phone', '-b'], timeout=480)

    def test_simulator_compiles_diagnostics_and_its_tests(self):
        with patch.object(ci, 'run') as run, patch.object(ci, 'passed_count', return_value=1):
            with tempfile.TemporaryDirectory() as directory:
                ci.xcodebuild_test('simulator', [], Path(directory) / 'test.xcresult', 1,
                                   scheme='Auraliva-Unit', deadline=time.monotonic() + 60)
            self.assertIn(ci.DIAGNOSTICS, run.call_args.args[0])
            self.assertIn('AURALIVA_DIAGNOSTICS', ci.DIAGNOSTICS)

    def test_ui_run_uses_booted_runtime_without_simulator_gui(self):
        with tempfile.TemporaryDirectory() as directory, patch.object(ci, 'run') as run, \
                patch.object(ci.subprocess, 'Popen') as spawn, patch.object(ci.time, 'sleep'):
            with self.assertRaises(ci.Failure):
                with ci.app_log('test-udid', Path(directory) / 'AppLog.log'):
                    raise ci.Failure('failed UI test')
            run.assert_not_called()
            spawn.assert_called_once()
            self.assertEqual(spawn.call_args.args[0][:5], ['xcrun', 'simctl', 'spawn', 'test-udid', 'log'])
            spawn.return_value.terminate.assert_called_once()
            spawn.return_value.wait.assert_called_once_with(timeout=30)

    def test_default_plan_is_check_only(self):
        with patch.object(ci, 'git', return_value=REVISION):
            plan = ci.make_plan()
        self.assertFalse(plan['full'])
        self.assertEqual(plan['only_testing'], [])
        self.assertFalse(plan['ui'])
        self.assertEqual(plan['ui_testing'], [])

    def test_empty_plan_does_not_start_simulator_or_count_as_passing_tests(self):
        with patch.object(ci, 'git', return_value=REVISION):
            plan = ci.make_plan()
        with patch.object(ci, 'prepare') as prepare:
            proof = ci.execute(plan)
        prepare.assert_not_called()
        self.assertTrue(proof['check_only'])
        self.assertEqual(proof['unit_passed'] + proof['ui_passed'], 0)

    def test_selected_tests_with_zero_passes_still_fail(self):
        with patch.object(ci, 'prepare'), patch.object(ci, 'xcodebuild_test', return_value=0):
            with self.assertRaises(ci.Failure):
                ci.execute(ci.make_plan(only=['AuralivaTests']))

    def test_full_plan_uses_both_targets(self):
        with patch.object(ci, 'git', return_value=REVISION):
            plan = ci.make_plan(full=True)
        self.assertTrue(plan['full'])
        self.assertEqual(plan['only_testing'], ['-only-testing:AuralivaTests'])
        self.assertEqual(plan['ui_testing'], ['-only-testing:AuralivaUITests'])

    def test_full_and_only_are_mutually_exclusive(self):
        with patch.object(ci, 'git', return_value=REVISION), self.assertRaises(ci.Failure):
            ci.make_plan(only=['AuralivaTests'], full=True)

    def test_cmd_test_without_scope_records_check_only(self):
        proof = dict(schema=1, sha=REVISION, tree=REVISION, unit_passed=0, ui_passed=0,
                     check_only=True)
        with (patch.object(ci, 'require_cloud'), patch.object(ci, 'git', return_value=REVISION),
              patch.object(ci, 'write_json'), patch.object(ci, 'summary') as summary,
              patch.object(ci, 'execute', return_value=proof) as execute):
            self.assertEqual(ci.main(['test']), 0)
        plan = execute.call_args.args[0]
        self.assertFalse(plan['full'])
        self.assertEqual(plan['only_testing'], [])
        self.assertIn('未运行模拟器测试', summary.call_args.args[0])

    def test_cmd_test_passes_explicit_full_to_plan(self):
        proof = dict(schema=1, sha=REVISION, tree=REVISION, unit_passed=0, ui_passed=0,
                     check_only=True)
        with (patch.object(ci, 'require_cloud'), patch.object(ci, 'git', return_value=REVISION),
              patch.object(ci, 'write_json'), patch.object(ci, 'summary'),
              patch.object(ci, 'execute', return_value=proof) as execute):
            self.assertEqual(ci.main(['test', '--full']), 0)
        self.assertTrue(execute.call_args.args[0]['full'])


class NotesTests(unittest.TestCase):
    def setUp(self):
        directory = tempfile.TemporaryDirectory()
        self.addCleanup(directory.cleanup)
        self.root = Path(directory.name)
        (self.root / 'project.yml').write_text("MARKETING_VERSION: '0.2.0'\n")
        patcher = patch.object(ci, 'ROOT', self.root)
        patcher.start()
        self.addCleanup(patcher.stop)
        self.enterContext(patch.object(ci, 'git', return_value=REVISION))

    def test_summary_links_to_exact_build_even_without_changelog(self):
        for bundle, _ in ci.CHANNELS.values():
            info = dict(CFBundleIdentifier=bundle, CFBundleShortVersionString='0.2.0')
            text = ci.ipa_summary(Path('test.ipa'), info)
            self.assertIn(f'https://github.com/ngbyspy/Auraliva/tree/{REVISION}', text)
            self.assertIn(f'/blob/{REVISION}/docs/source.md', text)

    def test_notes_include_only_current_version_list_entries(self):
        (self.root / 'CHANGELOG.md').write_text(
            '# 更新记录\n\n## 0.3.0（开发中）\n- 将来条目\n\n'
            '## 0.2.0（开发中）\n### 新增\n- 新增条目\n  补充说明\n'
            '### 修复\n- 修复条目\n\n## 0.1.0（已发布）\n- 历史条目\n')
        for bundle, _ in ci.CHANNELS.values():
            text = ci.ipa_summary(Path('test.ipa'), dict(CFBundleShortVersionString='0.2.0', CFBundleIdentifier=bundle))
            self.assertIn('### 新增\n- 新增条目\n  补充说明', text)
            self.assertIn('- 修复条目', text)
            self.assertNotIn('历史条目', text)
            self.assertNotIn('将来条目', text)
            self.assertIn(bundle, text)
            self.assertIn('未运行模拟器测试', text)

    def test_empty_or_missing_current_section_keeps_template(self):
        info = dict(CFBundleShortVersionString='0.2.0', CFBundleIdentifier='com.spy.auraliva')
        fallback = ci.ipa_summary(Path('test.ipa'), info)
        self.assertIn('Sideloadly', fallback)
        for body in ('## 0.2.0（开发中）\n### 新增\n### 修复\n', '## 0.1.0（已发布）\n- 历史条目\n', ''):
            (self.root / 'CHANGELOG.md').write_text(body)
            self.assertEqual(ci.ipa_summary(Path('test.ipa'), info), fallback)


class SelectorTests(unittest.TestCase):
    def test_manual_selectors(self):
        for good in ('AuralivaTests', 'AuralivaTests/PlaybackTests',
                     'AuralivaUITests/GlassScreenshots/testPlayerPullDownThreshold'):
            self.assertTrue(ci.SELECTOR.fullmatch(good), good)
        for bad in ('Other/Class', 'AuralivaTests/', 'AuralivaTests/a/b/c', '-only-testing:X', ''):
            self.assertFalse(ci.SELECTOR.fullmatch(bad), bad)

    def test_manual_batches_keep_targets_separate(self):
        with self.assertRaisesRegex(ci.Failure, '分批'):
            ci.make_plan(only=['AuralivaTests/PlaybackTests', 'AuralivaUITests/GlassScreenshots'])
        value = ci.make_plan(only=['AuralivaTests/PlaybackTests'])
        self.assertEqual(value['only_testing'], ['-only-testing:AuralivaTests/PlaybackTests'])
        self.assertFalse(value['ui'])
        value = ci.make_plan(only=['AuralivaUITests/GlassScreenshots'])
        self.assertEqual(value['only_testing'], [])
        self.assertEqual(value['ui_testing'], ['-only-testing:AuralivaUITests/GlassScreenshots'])
        self.assertTrue(value['ui'])
        with self.assertRaises(ci.Failure):
            ci.make_plan(only=['rm -rf'])


class WorkflowTests(unittest.TestCase):
    def test_simulator_batch_has_time_for_boot_and_bounded_cleanup(self):
        workflow = (ROOT / '.github/workflows/ci.yml').read_text()
        self.assertEqual(ci.UI_MINUTES, 24)
        job, verify, logs, results = map(int, re.findall(r'timeout-minutes: (\d+)', workflow))
        self.assertGreaterEqual(verify - ci.BATCH_MINUTES, 1)
        self.assertGreaterEqual(logs, 2)
        self.assertGreaterEqual(results, 4)
        self.assertGreaterEqual(job - verify - logs - results, 3)
        self.assertLessEqual(job, 38)

    def test_failure_logs_are_uploaded_independently_before_results(self):
        workflow = (ROOT / '.github/workflows/ci.yml').read_text()
        self.assertIn('set -euo pipefail', workflow)
        self.assertEqual(workflow.count('2>&1 | tee Verification.log'), 2)
        verify, logs, results = workflow.split('      - name: Upload ')
        self.assertIn('id: verify', verify)
        for step in (logs, results):
            self.assertIn('always()', step)
            self.assertIn('steps.verify.outcome', step)
            self.assertIn('actions/upload-artifact@v7', step)
        for path in ['.ship/', 'Verification.log', 'TestResults.log', 'UIResults.log']:
            self.assertIn(path, logs)
        self.assertIn('name: auraliva-test-', logs)
        self.assertIn('name: auraliva-xcresult-', results)
        for path in ['TestResults.xcresult', 'build/UIResults.xcresult', 'build/screenshots', 'AppLog.log']:
            self.assertNotIn(path, logs)
            self.assertIn(path, results)

    def test_only_manual_read_only_tasks(self):
        folder = ROOT / '.github/workflows'
        self.assertEqual({p.name for p in folder.glob('*.y*ml')}, {'ci.yml', 'ipa.yml', 'minidisc.yml'})
        for path in folder.glob('*.yml'):
            text = path.read_text()
            self.assertIn('\non:\n  workflow_dispatch:\n', text)
            self.assertNotRegex(text, r'(?m)^  (?:push|schedule|pull_request|workflow_run):')
            self.assertNotIn(': write', text)
            self.assertIn('persist-credentials: false', text)
            self.assertIn('runs-on: xcode-27', text)
            if path.name == 'minidisc.yml':
                self.assertIn('\npermissions: {}\n', text)
            else:
                self.assertIn('\npermissions:\n  contents: read\n', text)
                self.assertIn('uv run --locked tools/ci.py check', text)

    def test_reference_build_is_pinned_and_separate(self):
        text = (ROOT / '.github/workflows/minidisc.yml').read_text()
        self.assertEqual(text.count('uses: actions/checkout@'), 1)
        self.assertIn('repository: Loriage/Minidisc', text)
        self.assertIn('ref: b5bc7773a9e8703db2d1e9fde97ff49f6649bdc5', text)
        self.assertNotIn('secrets.', text)
        self.assertIn('-onlyUsePackageVersionsFromResolvedFile', text)
        self.assertIn('-configuration Release', text)
        self.assertIn('CODE_SIGNING_ALLOWED=NO', text)
        self.assertIn('cp LICENSE COPYRIGHT NOTICE dist/', text)
        self.assertIn('if-no-files-found: error', text)

    def test_only_ipa_task_packages_an_artifact(self):
        ipa = (ROOT / '.github/workflows/ipa.yml').read_text()
        tests = (ROOT / '.github/workflows/ci.yml').read_text()
        self.assertIn('tools/ci.py test', tests)
        self.assertNotIn('tools/ci.py ipa', tests)
        self.assertIn('tools/ci.py ipa --channel "$CHANNEL"', ipa)
        self.assertIn('default: standard', ipa)
        self.assertIn('options: [standard, dev]', ipa)
        self.assertNotIn('tools/ci.py test', ipa)
        self.assertIn('steps.package.outputs.path', ipa)
        self.assertIn('dist/SHA256SUMS.txt', ipa)
        self.assertIn('if-no-files-found: error', ipa)

    def test_ci_workflow_full_is_opt_in(self):
        tests = (ROOT / '.github/workflows/ci.yml').read_text()
        self.assertIn('default: false', tests)
        self.assertNotIn('default: true', tests)
        self.assertIn('if [ "${FULL}" = "true" ]; then', tests)
        self.assertIn('tools/ci.py test --full', tests)
        self.assertIn('tools/ci.py test --only', tests)
        self.assertIn('未指定有效测试范围', tests)
        self.assertIn('未运行模拟器测试', tests)
        self.assertNotIn('only 留空时也按全量', tests)

    def test_requires_our_own_manually_started_macos_job(self):
        env = dict(GITHUB_REPOSITORY='ngbyspy/Auraliva', GITHUB_ACTIONS='true',
                   GITHUB_EVENT_NAME='workflow_dispatch')
        with patch.object(ci.sys, 'platform', 'darwin'), github_env(**env):
            ci.require_cloud()
            for invalid in [dict(GITHUB_REPOSITORY='other/app'), dict(GITHUB_ACTIONS='false'),
                            dict(GITHUB_EVENT_NAME='push')]:
                with github_env(**invalid), self.assertRaises(ci.Failure):
                    ci.require_cloud()
        with patch.object(ci.sys, 'platform', 'win32'), github_env(**env), self.assertRaises(ci.Failure):
            ci.require_cloud()

    def test_dispatch_packages_one_channel_without_simulator(self):
        with tempfile.TemporaryDirectory() as folder:
            root = Path(folder)
            output = root / 'output'
            ipa = root / 'dist/Auraliva-0.4.0-build2.ipa'
            env = dict(GITHUB_OUTPUT=str(output), GITHUB_RUN_NUMBER='2', GITHUB_RUN_ATTEMPT='1')
            with (patch.object(ci, 'ROOT', root), github_env(**env),
                  patch.object(ci, 'require_cloud'), patch.object(ci, 'summary') as summary,
                  patch.object(ci, 'git', return_value=REVISION) as git,
                  patch.object(ci, 'prepare') as prepare, patch.object(ci, 'build_ipa') as build):
                build.return_value = ipa, dict(CFBundleShortVersionString='0.4.0', CFBundleIdentifier='com.spy.auraliva')
                self.assertEqual(ci.main(['ipa']), 0)
                prepare.assert_called_once_with(simulator=False)
                build.assert_called_once_with('2', 'standard')
                git.assert_called_once_with('rev-parse', 'HEAD')
                self.assertIn(f'/tree/{REVISION}', summary.call_args.args[0])
                self.assertEqual(output.read_text(), f'name={ipa.stem}\npath=dist/{ipa.name}\n')


if __name__ == '__main__':
    unittest.main()
