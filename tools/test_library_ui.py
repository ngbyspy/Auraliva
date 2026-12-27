"""Check the settings entry points and the completed scan summary without an iOS SDK."""
from pathlib import Path
import unittest


ROOT = Path(__file__).resolve().parents[1]


def read(relative):
    return (ROOT / relative).read_text(encoding='utf8')


class LibraryUITests(unittest.TestCase):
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
