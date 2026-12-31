"""Offline checks of the paired resources and UI integration, without an iOS SDK."""
from pathlib import Path
import re
import unittest


ROOT = Path(__file__).resolve().parents[1]


def read(relative):
    return (ROOT / relative).read_text(encoding='utf8')


class LibraryUITests(unittest.TestCase):
    def test_standalone_stars_and_song_controls_share_favorites(self):
        for page in ('CollectionPage', 'LibraryView', 'NowPlayingView'):
            source = read(f'App/{page}.swift')
            with self.subTest(page=page):
                self.assertIn('favorite: { library.toggleFavorite($0) }', source)
                self.assertIn('pin: { library.togglePin($0) }', source)
                self.assertEqual(source.count('library.toggleFavorite('), 2)
                if page == 'NowPlayingView':
                    star = source.partition('private func titleBlock(compact:')[2].partition('Menu {')[0]
                    self.assertIn('Button { library.toggleFavorite(current) }', star)
                    self.assertIn('Image(systemName: current.isFavorite ? "star.fill" : "star")', star)
                    self.assertIn('current.isFavorite ? appText("取消收藏") : appText("设为收藏")', star)
                    self.assertNotIn('.disabled(', star)
                else:
                    self.assertRegex(source, r'\.swipeActions\(edge: \.leading, allowsFullSwipe: false\) \{'
                                             r'\s+SongContextRow.starSwipeButton\(track\) \{ library.toggleFavorite\(track\) \}')
        chrome = read('App/MusicChrome.swift')
        star = chrome.partition('static func starSwipeButton(')[2].partition('\n    }')[0]
        self.assertIn('Button(action: action)', star)
        self.assertIn('systemImage: track.isFavorite ? "star.slash" : "star"', star)
        self.assertNotIn('.disabled(', star)
        self.assertIn('FavoriteMark(isFavorite: track.isFavorite', chrome)
        self.assertIn('LibraryMenuContents(sections:', chrome)
        quick = chrome.partition('MenuGroup(id: "songActions"')[2].partition(']),')[0]
        self.assertEqual(re.findall(r'MenuAction\(id: "([^"]+)"', quick), ['favorite', 'pin'])
        self.assertIn('handlers.favorite(track)', quick)
        self.assertIn('handlers.pin(track)', quick)

    def test_favorite_songs_uses_a_distinct_id_and_frontam_cover(self):
        store = read('App/LibraryStore.swift')
        self.assertIn('[favoriteSongsPlaylist] + snapshot.playlists', store)
        self.assertIn('snapshot.didSeedFavoriteSongs ? nil', store)
        self.assertIn('addFavorites(seed.trackIDs, to: &initial)', store)
        self.assertIn('Playlist(id: Playlist.favoriteSongsID, name: appText("喜爱歌曲")', store)
        self.assertIn('let playlist = library.playlist(id: id)', read('App/LibraryView.swift'))
        playlists = read('App/PlaylistBrowser.swift')
        self.assertIn('library.displayedPlaylists.filter', playlists)
        self.assertIn('ForEach(library.displayedPlaylists)', playlists)
        self.assertIn('FrontAMCore.ArtworkView(artwork: .favorites', playlists)
        self.assertNotIn('library.snapshot.playlists.isEmpty', playlists)
        self.assertIn('guard let playlist, !playlist.isFavoriteSongs, !isFiltering', read('App/CollectionPage.swift'))

    def test_home_is_first_and_playlists_open_from_the_library(self):
        library = read('App/LibraryView.swift')
        self.assertIn('var tab = AppTab.home', library)
        for binding in (r'value: ', r'\.tag\('):
            self.assertEqual(re.findall(binding + r'AppTab\.(\w+)', library), ['home', 'library', 'favorites', 'search'])
        links = re.findall(r'libraryLink\(appText\("([^"]+)"\), icon: "[^"]+", route: \.(\w+)\)', library)
        self.assertEqual(links[:2], [('歌单', 'playlists'), ('艺术家', 'artists')])
        self.assertRegex(library, r'case \.playlists:\s+PlaylistHome\(')
        self.assertNotIn('playlistPath', library)
        self.assertIn('NavigationStack(path: $nav.favoritesPath)', library)
        self.assertIn('page(library.pinnedTracks, title: appText("置顶项"), kind: .favorites, showsBack: false)', library)
        self.assertEqual(self.strings('en')['主页'], 'Home')
        self.assertEqual(self.strings('zh-Hans')['主页'], '主页')

    def test_home_motion_is_localized_and_independent_of_volume(self):
        settings = read('App/SettingsView.swift')
        home = read('App/HomeView.swift')
        for source in (settings, home):
            self.assertIn('@AppStorage(HomeBubbleMotion.key)', source)
        self.assertIn('motionPercent: reduceMotion || voiceOver ? 0 : motionPercent', home)
        section = settings.split('private struct HomeBubbleSection')[1].split('private struct AppVolumeSection')[0]
        self.assertIn('.accessibilityValue(readout)', section)
        self.assertNotIn('appVolume', section)
        for key in ('气泡运动幅度', '设为 0% 可让歌曲气泡静止。空间不足时，气泡会自动缩小移动范围。'):
            self.assertIn(key, section)
            self.assertEqual(self.strings('zh-Hans')[key], key)
            self.assertNotEqual(self.strings('en')[key], key)

    def test_pin_labels_and_symbols_are_separate_from_the_three_stars(self):
        library = read('App/LibraryView.swift')
        self.assertIn('Tab("置顶项", systemImage: "pin.fill", value: AppTab.favorites)', library)
        self.assertIn('Label("置顶项", systemImage: "pin.fill") }.tag(AppTab.favorites)', library)
        keys = ('置顶项', '置顶', '取消置顶', '设为收藏', '喜欢', '取消喜欢', '取消收藏', '喜爱歌曲')
        for lang, labels in [('zh-Hans', ['置顶', '置顶', '取消置顶', '收藏', '收藏', '取消收藏', '取消收藏', '喜爱歌曲']),
                             ('en', ['Pins', 'Pin', 'Unpin', 'Favorite', 'Favorite', 'Undo Favorite', 'Undo Favorite', 'Favorite Songs'])]:
            strings = self.strings(lang)
            self.assertEqual([strings[key] for key in keys], labels)
            for key, text in strings.items():
                if re.search('收藏|喜欢|喜爱', key):
                    self.assertNotRegex(text, '置顶|[Pp]in')
        chrome = read('App/MusicChrome.swift')
        self.assertIn('isPinned ? appText("取消置顶") : appText("置顶")', chrome)
        self.assertIn('isPinned ? "pin.slash" : "pin"', chrome)
        self.assertIn('track.isFavorite ? "star.slash.fill" : "star.fill"', chrome)
        menu = read('Integration/FrontAM/pin-menu.patch')
        self.assertIn('title: pinned ? playerText("取消置顶") : playerText("置顶"), '
                      'systemImage: pinned ? "pin.slash" : "pin") { actions.togglePin(track.id) }', menu)
        self.assertNotRegex(menu, r'(?m)^\+.*"star')

    def test_playlist_grid_and_list_both_zoom_from_the_cover(self):
        playlists = read('App/PlaylistBrowser.swift')
        grid = playlists.split('private var grid: some View {', 1)[1].split('private var list:', 1)[0]
        rows = playlists.split('private var list: some View {', 1)[1].split('private func playlistGroups', 1)[0]
        for layout in (grid, rows):
            self.assertRegex(layout, r'DetailZoomLink\(route: \.playlist\(playlist.id\), grid: \.playlists\) \{\s+PlaylistCover\(')
            self.assertNotIn('onOpen(.playlist(', layout)
        self.assertIn('SectionsMenu(sections: groups)', rows)
        self.assertIn('.swipeActions(allowsFullSwipe: false)', rows)
        self.assertIn('.modifier(ActionsContext(', rows)

    def test_search_routing_preserves_the_global_tab_and_covers_every_local_entry(self):
        library = read('App/LibraryView.swift')
        self.assertIn('.searchable(text: $nav.query, isPresented: $nav.searchFieldFocused,', library)
        self.assertIn('.searchReselect(title: appText("搜索")) { nav.searchFieldFocused = true }', library)
        for query in ('artistQuery', 'albumQuery'):
            self.assertIn(f'LibrarySearchBar(query: $nav.{query},', library)
        collection = read('App/CollectionPage.swift')
        self.assertIn('supportsSearch && !editing', collection)
        self.assertIn('var supportsSearch: Bool { kind != .search }', collection)
        self.assertIn('LibrarySearchBar(query: $query', collection)
        self.assertIn('kind == .songs ? .songs : .detail', collection)
        playlists = read('App/PlaylistBrowser.swift')
        self.assertIn('LibrarySearchBar(query: $query', playlists)
        self.assertIn('SongPickerSearch(query: $query)', playlists)
        for file in (ROOT / 'App').glob('*.swift'):
            if file.name != 'LibrarySearchBar.swift':
                self.assertEqual(file.read_text(encoding='utf8').count('.searchable('),
                                 int(file.name == 'LibraryView.swift'), file.name)

    def test_new_search_uses_frontam_and_the_picker_drawer(self):
        source = read('App/LibrarySearchBar.swift')
        self.assertIn('.librarySearchable(text: $query', source)
        self.assertIn(r'.environment(\.libraryNavigationChrome, chrome)', source)
        self.assertIn('.navigationBarBehavior(prompt: nil, hidesNavBarOnSearch: false)', source)
        self.assertIn('placement: .navigationBarDrawer(displayMode: .always)', source)
        self.assertNotIn('UISearchController(', source)
        self.assertNotIn('SearchBarPlacement()', read('App/SearchTabReselect.swift'))
        self.assertIn('Toggle("使用新版搜索栏", isOn: $useFrontSearch)', read('App/SettingsView.swift'))
        for file in ('App/SettingsView.swift', 'App/LibrarySearchBar.swift'):
            self.assertIn('@AppStorage(SearchBarPreference.key) private var useFrontSearch = true', read(file))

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
        for control in ('AnimationDiagnosticsSection()', 'LibraryStore.albumLookupKey',
                        'PlayerSettingsSection()'):
            self.assertIn(control, read('App/SettingsView.swift'))
            self.assertNotIn(control, folders)
        self.assertIn('library.scanSummary', folders)
        self.assertIn('library.cancelScan()', read('App/PlaylistBrowser.swift'))
        for page in ('LibraryView', 'PlaylistBrowser'):
            self.assertNotIn('library.scanSummary', read(f'App/{page}.swift'))
