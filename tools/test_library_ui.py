"""Offline checks of the paired resources and UI integration, without an iOS SDK."""
from pathlib import Path
import re
import unittest


ROOT = Path(__file__).resolve().parents[1]


def read(relative):
    return (ROOT / relative).read_text(encoding='utf8')


class LibraryUITests(unittest.TestCase):
    def strings(self, language):
        rows = read(f'App/{language}.lproj/Localizable.strings').splitlines()
        table = dict(re.findall(r'^"([^"]+)" = "([^"]+)";$', '\n'.join(rows), re.M))
        self.assertEqual(len(table), len(rows))
        return table

    def test_translation_keys_and_placeholders(self):
        english = self.strings('en')
        chinese = self.strings('zh-Hans')
        self.assertEqual(english.keys(), chinese.keys())
        for key in english:
            self.assertNotRegex(english[key], r'[\u4e00-\u9fff]', key)
            for table in (english, chinese):
                self.assertEqual(re.findall(r'%(?:@|lld|\.1f)', key),
                                 re.findall(r'%(?:@|lld|\.1f)', table[key]), key)
        for path in (ROOT / 'App').glob('*.swift'):
            if path.name == 'ScreenshotFixture.swift':
                continue
            for key in re.findall(r'"([^"\n]*[\u4e00-\u9fff][^"\n]*)"', path.read_text(encoding='utf8')):
                if '\\(' not in key and not key.startswith(('//', ' ')):
                    self.assertIn(key, english, path.name)

    def test_device_defaults_and_both_player_languages(self):
        self.assertIn('developmentLanguage: en', read('project.yml'))
        for file in ('App/AuralivaApp.swift', 'App/SettingsView.swift', 'App/LibraryView.swift'):
            self.assertIn('@AppStorage(AppLanguage.key) private var language: AppLanguage = .english', read(file))
        self.assertIn('environment(\\.locale, language.locale)', read('App/AuralivaApp.swift'))
        integration = read('Integration/FrontAM/language.patch')
        self.assertIn('string(forKey: "auralivaLanguage") ?? "en"', integration)
        self.assertIn('bundle: PlayerLanguage.bundle', integration)
        self.assertEqual(integration.count('+    coreText(value)'), 2)
        self.assertIn('playerText("导入本地歌词")', integration)
        for key in re.findall(r'playerText\("([^"]+)"\)', integration):
            if '\\(' not in key:
                self.assertIn(key, self.strings('en'))

    def test_settings_are_separate_from_folder_access(self):
        self.assertIn('action: commands.showSettings', read('App/MusicChrome.swift'))
        self.assertIn('SettingsView(library: library)', read('App/LibraryView.swift'))
        folders = read('App/SourcesView.swift')
        for control in ('AnimationDiagnosticsSection()', 'LibraryStore.albumLookupKey', 'PlayerSettingsSection()'):
            self.assertIn(control, read('App/SettingsView.swift'))
            self.assertNotIn(control, folders)
        self.assertIn('library.scanSummary', folders)
        self.assertIn('library.cancelScan()', read('App/PlaylistBrowser.swift'))
        for page in ('LibraryView', 'PlaylistBrowser'):
            self.assertNotIn('library.scanSummary', read(f'App/{page}.swift'))
