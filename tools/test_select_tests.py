"""Python-only regression checks; these do not build or run the iOS app."""

import json
from pathlib import Path
import re
import subprocess
import sys
import tempfile
import unittest

from select_tests import MAPPING, select_tests


ROOT = Path(__file__).resolve().parents[1]
FULL = ["-only-testing:AuralivaTests"]


class SelectionTests(unittest.TestCase):
    def test_home_files_are_mapped_without_forcing_the_full_suite(self):
        for component in ("HomeLayout", "HomeView", "HomeDock", "HomeSongs", "HomeProfile",
                          "SettingsView", "FrontPlayback"):
            with self.subTest(component=component):
                result = select_tests([f"App/{component}.swift"])
                self.assertFalse(result["full"])
                self.assertIn("-only-testing:AuralivaTests/HomeTests", result["only_testing"])
                self.assertEqual(result["ui_testing"], ["-only-testing:AuralivaUITests"])

    def test_app_volume_selects_mixer_and_settings_coverage(self):
        for path in ("App/AppVolume.swift", "App/SettingsView.swift", "App/LibraryView.swift",
                     "App/PlayerStore.swift", "App/EnginePlayer.swift", "App/AudioPath.swift"):
            with self.subTest(path=path):
                result = select_tests([path])
                self.assertFalse(result["full"])
                self.assertFalse(result["recommend_full"])
                self.assertIn("-only-testing:AuralivaTests/AppVolumeTests", result["only_testing"])
                self.assertEqual(result["screenshots"], path in (
                    "App/AppVolume.swift", "App/SettingsView.swift", "App/LibraryView.swift"))
        self.assertEqual(select_tests(["Tests/AppVolumeTests.swift"])["only_testing"],
                         ["-only-testing:AuralivaTests/AppVolumeTests"])

    def test_front_lyrics_mapping(self):
        result = select_tests(["App/FrontLyrics.swift"])
        self.assertFalse(result["full"])
        self.assertFalse(result["screenshots"])
        self.assertEqual(result["only_testing"], ["-only-testing:AuralivaTests/FrontLyricsTests"])
        for path in ("App/FrontPlayback.swift", "App/NowPlayingView.swift"):
            with self.subTest(path=path):
                self.assertIn("-only-testing:AuralivaTests/FrontLyricsTests",
                              select_tests([path])["only_testing"])

    def test_track_version_mapping(self):
        result = select_tests(["App/TrackVersions.swift"])
        self.assertFalse(result["full"])
        self.assertFalse(result["screenshots"])
        self.assertEqual(result["only_testing"], ["-only-testing:AuralivaTests/TrackVersionTests"])
        for path in ("App/LibraryStore.swift", "App/PlayerStore.swift", "App/Track.swift",
                     "App/LibraryCatalog.swift", "App/FrontPlayback.swift", "App/ReleaseMatching.swift",
                     "App/PlaylistBrowser.swift", "App/LibraryView.swift", "App/CollectionPage.swift"):
            with self.subTest(path=path):
                self.assertIn("-only-testing:AuralivaTests/TrackVersionTests",
                              select_tests([path])["only_testing"])
        self.assertEqual(select_tests(["Tests/TrackVersionTests.swift"])["only_testing"],
                         ["-only-testing:AuralivaTests/TrackVersionTests"])

    def test_quality_version_performance_coverage(self):
        for path, classes in {
            "App/ReleaseMatching.swift": ("MusicBrainzTests", "LibraryIndexAndPersistenceTests", "SearchResultsTests"),
            "App/PlayerStore.swift": ("MiniAccessoryStabilityTests", "GaplessPlaybackTests"),
            "App/PlaylistBrowser.swift": ("PlaylistManagementTests", "LibraryCatalogTests"),
        }.items():
            with self.subTest(path=path):
                result = select_tests([path])
                self.assertFalse(result["full"])
                for name in classes:
                    self.assertIn(f"-only-testing:AuralivaTests/{name}", result["only_testing"])

    def test_m4a_audio_info_mapping(self):
        result = select_tests(["App/M4AAudioInfo.swift"])
        self.assertFalse(result["full"])
        self.assertFalse(result["screenshots"])
        for name in ("FolderScanTests", "PlaybackQueueTests", "ArtistTagTests", "M4AAudioInfoTests"):
            self.assertIn(f"-only-testing:AuralivaTests/{name}", result["only_testing"])
        self.assertIn("-only-testing:AuralivaTests/M4AAudioInfoTests",
                      select_tests(["App/Track.swift"])["only_testing"])
        self.assertIn("-only-testing:AuralivaTests/M4AAudioInfoTests",
                      select_tests(["App/AudioScanner.swift"])["only_testing"])

    def test_new_search_bar_selection(self):
        for path in ("App/LibrarySearchBar.swift", "App/SettingsView.swift"):
            result = select_tests([path])
            self.assertTrue(result["screenshots"])
            self.assertIn("-only-testing:AuralivaTests/LibrarySearchBarTests", result["only_testing"])
        result = select_tests(["App/LibrarySearchBar.swift"])
        for name in ("SearchResultsTests", "PlaylistSearchCacheTests"):
            self.assertIn(f"-only-testing:AuralivaTests/{name}", result["only_testing"])

    def test_language_and_settings_select_localization_and_ui(self):
        for path in ("App/AppLanguage.swift", "App/SettingsView.swift"):
            result = select_tests([path])
            self.assertTrue(result["screenshots"])
            self.assertIn("-only-testing:AuralivaTests/AppLanguageTests", result["only_testing"])

    def test_settings_selects_diagnostics_and_ui(self):
        result = select_tests(['App/SettingsView.swift'])
        self.assertTrue(result['screenshots'])
        self.assertIn('-only-testing:AuralivaTests/AnimationDiagnosticsTests', result['only_testing'])

    def test_front_player_selection(self):
        result = select_tests(["App/FrontPlayback.swift"])
        self.assertTrue(result["screenshots"])
        for name in ("MiniAccessoryStabilityTests", "PlayerCardDragTests", "LyricPlaybackTests", "PlaybackQueueTests"):
            self.assertIn(f"-only-testing:AuralivaTests/{name}", result["only_testing"])
        for path in ("project.frontam.yml", "Integration/FrontAM/player.patch", "Integration/FrontAM/Package.swift"):
            result = select_tests([path])
            self.assertFalse(result["full"])
            self.assertTrue(result["recommend_full"])
            self.assertEqual(result["only_testing"], [])
            self.assertFalse(result["screenshots"])

    def test_diagnostic_changes_include_measurements_and_ui(self):
        for file in ('App/AnimationDiagnostics.swift', 'App/PlayerCardTransition.swift', 'App/HomeDock.swift'):
            result = select_tests([file])
            self.assertIn('-only-testing:AuralivaTests/AnimationDiagnosticsTests', result['only_testing'])
            self.assertTrue(result['screenshots'])

    def test_automatic_lookup_guard_and_settings_keep_opt_in_coverage(self):
        for path in ('App/LibraryStore.swift', 'App/SourcesView.swift', 'App/SettingsView.swift'):
            self.assertIn('-only-testing:AuralivaTests/MusicBrainzTests', select_tests([path])['only_testing'])

    def test_engine_keeps_playback_and_player_integration_without_screenshots(self):
        result = select_tests(["App/EnginePlayer.swift"])
        self.assertFalse(result["full"])
        self.assertFalse(result["screenshots"])
        for name in ("PlaybackQueueTests", "AudioPathTests", "GaplessPlaybackTests",
                     "FolderScanTests", "FolderPlaylistTests",
                     "AudioSessionRatePolicyTests", "EngineSwitchContinuityTests",
                     "InterruptionPositionTests", "InterruptionResumeTests"):
            self.assertIn(f"-only-testing:AuralivaTests/{name}", result["only_testing"])

    def test_transport_fader_keeps_engine_dependents_and_envelope_regressions(self):
        fader = select_tests(["App/TransportFader.swift"])
        driver = select_tests(["App/TransportEnvelopeDriver.swift"])
        self.assertFalse(driver["full"])
        self.assertFalse(driver["screenshots"])
        self.assertEqual(fader["only_testing"], driver["only_testing"])
        engine = select_tests(["App/EnginePlayer.swift"])
        store = select_tests(["App/PlayerStore.swift"])
        self.assertFalse(fader["full"])
        self.assertFalse(fader["screenshots"])
        self.assertEqual(fader["only_testing"], engine["only_testing"])
        self.assertIn("-only-testing:AuralivaTests/TrackVersionTests", store["only_testing"])
        self.assertTrue(set(fader["only_testing"]).issubset(set(store["only_testing"])))
        self.assertIn("-only-testing:AuralivaTests/TransportFaderTests", fader["only_testing"])

    def test_now_playing_keeps_lyrics_coverage_and_screenshots(self):
        result = select_tests(["App/NowPlayingView.swift"])
        self.assertTrue(result["screenshots"])
        self.assertIn("-only-testing:AuralivaTests/MigrationAndLyricsTests", result["only_testing"])
        self.assertIn("-only-testing:AuralivaTests/LyricPlaybackTests", result["only_testing"])
        self.assertIn("-only-testing:AuralivaTests/PlayerCardRenderingTests", result["only_testing"])

    def test_mixed_paths_union_and_deduplicate(self):
        engine = select_tests(["App/EnginePlayer.swift"])
        ui = select_tests(["App/NowPlayingView.swift"])
        mixed = select_tests(["App/EnginePlayer.swift", "App/NowPlayingView.swift", "App/EnginePlayer.swift"])
        self.assertEqual(mixed["only_testing"], sorted(set(engine["only_testing"] + ui["only_testing"])))
        self.assertTrue(mixed["screenshots"])

    def test_card_progress_keeps_rendering_regressions(self):
        for path in ("App/PlayerCard.swift", "App/DetailZoom.swift"):
            with self.subTest(path=path):
                result = select_tests([path])
                self.assertFalse(result["full"])
                self.assertTrue(result["screenshots"])
                self.assertIn("-only-testing:AuralivaTests/PlayerCardRenderingTests", result["only_testing"])
                self.assertIn("-only-testing:AuralivaTests/" +
                              ("SearchResultsTests" if path == "App/DetailZoom.swift" else "BrowseAndArtworkPerformanceTests"),
                              result["only_testing"])

    def test_shell_changes_keep_the_accessory_mini_regression(self):
        for path in ("App/LibraryView.swift", "App/PlayerCard.swift"):
            with self.subTest(path=path):
                self.assertIn("-only-testing:AuralivaTests/MiniAccessoryStabilityTests",
                              select_tests([path])["only_testing"])

    def test_player_presentation_keeps_the_dismiss_pan_rule(self):
        result = select_tests(["App/PlayerPresentation.swift"])
        self.assertFalse(result["full"])
        self.assertTrue(result["screenshots"])
        self.assertIn("-only-testing:AuralivaTests/ArtworkSwipeTests", result["only_testing"])
        self.assertIn("-only-testing:AuralivaTests/PlayerCardDragTests", result["only_testing"])

    def test_player_card_transition_runs_its_pull_tests_and_screenshots(self):
        result = select_tests(["App/PlayerCardTransition.swift"])
        self.assertFalse(result["full"])
        self.assertTrue(result["screenshots"])
        self.assertIn("-only-testing:AuralivaTests/PlayerCardDragTests", result["only_testing"])

    def test_search_changes_keep_matching_and_cache_regressions(self):
        for path in ("App/LibraryStore.swift", "App/LibraryView.swift", "App/LibraryCatalog.swift"):
            with self.subTest(path=path):
                self.assertIn("-only-testing:AuralivaTests/PlaylistSearchCacheTests",
                              select_tests([path])["only_testing"])
        for path in ("App/CollectionPage.swift", "App/PlaylistBrowser.swift"):
            with self.subTest(path=path):
                self.assertIn("-only-testing:AuralivaTests/SearchResultsTests",
                              select_tests([path])["only_testing"])

    def test_uncertain_inputs_do_not_force_full(self):
        for path in ("tools/select_tests.py", "tools/test_select_tests.py",
                     ".github/workflows/ios.yml"):
            with self.subTest(path=path):
                result = select_tests([path])
                self.assertFalse(result["full"])
                self.assertFalse(result["recommend_full"])
                self.assertEqual(result["only_testing"], [])
                self.assertFalse(result["screenshots"])

        unit_tests = select_tests(["Tests/PlaybackTests.swift"])
        self.assertFalse(unit_tests["full"])
        self.assertFalse(unit_tests["recommend_full"])
        self.assertFalse(unit_tests["screenshots"])
        self.assertIn("-only-testing:AuralivaTests/PlaybackQueueTests",
                      unit_tests["only_testing"])
        ui_tests = select_tests(["UITests/GlassScreenshots.swift"])
        self.assertFalse(ui_tests["full"])
        self.assertFalse(ui_tests["recommend_full"])
        self.assertTrue(ui_tests["screenshots"])
        self.assertEqual(ui_tests["ui_testing"],
                         ["-only-testing:AuralivaUITests/GlassScreenshots"])

        for path in ("project.yml", "project.frontam.yml",
                     "Integration/FrontAM/Package.swift",
                     "Integration/FrontAM/player.patch", "unknown.config"):
            with self.subTest(path=path):
                result = select_tests([path])
                self.assertFalse(result["full"])
                self.assertTrue(result["recommend_full"])
                self.assertEqual(result["only_testing"], [])
                self.assertFalse(result["screenshots"])

        self.assertEqual(select_tests(["App/EnginePlayer.swift"], full=True)["only_testing"], FULL)
        self.assertTrue(select_tests(["App/EnginePlayer.swift"], full=True)["full"])
        empty = select_tests([])
        self.assertFalse(empty["full"])
        self.assertTrue(empty["recommend_full"])
        self.assertEqual(empty["only_testing"], [])

    def test_unmapped_app_paths_select_all_units_and_list_every_file(self):
        paths = ["App/NewView.swift", "App/Other.swift"]
        result = select_tests(paths)
        self.assertEqual(result["only_testing"], FULL)
        self.assertFalse(result["screenshots"])
        self.assertFalse(result["full"])
        self.assertTrue(result["recommend_full"])
        for path in paths:
            self.assertIn(path, result["reason"])
        self.assertTrue(select_tests(paths + ["App/PlayerCard.swift"])["screenshots"])

    def test_docs_add_no_tests_but_never_hide_sensitive_paths(self):
        docs = ["README.md", "AGENTS.md", "docs/example.txt", "App/notes.md",
                "tools/README.md", "Tests/notes.md", "UITests/notes.md",
                ".github/workflows/notes.md", "Integration/FrontAM/README.md",
                "LICENSE", "docs/licenses/GPL-3.0.txt"]
        result = select_tests(docs)
        self.assertEqual(result["only_testing"], [])
        self.assertEqual(result["ui_testing"], [])
        self.assertFalse(result["screenshots"])
        self.assertFalse(result["full"])
        self.assertFalse(result["recommend_full"])
        self.assertEqual(select_tests(docs + ["App/EnginePlayer.swift"]),
                         select_tests(["App/EnginePlayer.swift"]))
        config = select_tests(docs + ["project.yml"])
        self.assertFalse(config["full"])
        self.assertTrue(config["recommend_full"])
        self.assertEqual(config["only_testing"], [])

    def test_tooling_changes_run_only_python_checks(self):
        for path in ("tools/ci.py", "tools/ship.py", "tools/frontam.py",
                     ".github/workflows/ci.yml", ".github/workflows/ipa.yml",
                     "pyproject.toml", "uv.lock", ".python-version"):
            with self.subTest(path=path):
                result = select_tests([path])
                self.assertFalse(result["full"])
                self.assertFalse(result["recommend_full"])
                self.assertEqual(result["only_testing"], [])
                self.assertEqual(result["ui_testing"], [])
                self.assertFalse(result["screenshots"])
                self.assertIn("static checks", result["reason"])

    def test_resource_changes_do_not_select_simulator_tests(self):
        for path in ("App/Assets.xcassets/AppIcon.appiconset/AppIcon.png",
                     "App/Assets.xcassets/AccentColor.colorset/Contents.json",
                     "App/en.lproj/Localizable.strings",
                     "App/zh-Hans.lproj/InfoPlist.strings"):
            with self.subTest(path=path):
                result = select_tests([path])
                self.assertFalse(result["full"])
                self.assertFalse(result["recommend_full"])
                self.assertEqual(result["only_testing"], [])
                self.assertEqual(result["ui_testing"], [])
                self.assertFalse(result["screenshots"])

    def test_global_configuration_recommends_full_without_selecting(self):
        for path in ("project.yml", "project.frontam.yml",
                     "Integration/FrontAM/Package.swift",
                     "Integration/FrontAM/player.patch"):
            with self.subTest(path=path):
                result = select_tests([path])
                self.assertFalse(result["full"])
                self.assertTrue(result["recommend_full"])
                self.assertEqual(result["only_testing"], [])
                self.assertEqual(result["ui_testing"], [])
                self.assertFalse(result["screenshots"])

    def test_unknown_paths_recommend_full_without_selecting(self):
        result = select_tests(["unknown.config", "scripts/release.sh"])
        self.assertFalse(result["full"])
        self.assertTrue(result["recommend_full"])
        self.assertEqual(result["only_testing"], [])
        self.assertFalse(result["screenshots"])
        self.assertIn("unknown.config", result["reason"])

    def test_audited_files_and_classes_exist(self):
        classes = set()
        for source in (ROOT / "Tests").glob("*.swift"):
            classes.update(re.findall(r"final class (\w+): XCTestCase", source.read_text()))
        for path, (selected, _) in MAPPING.items():
            with self.subTest(path=path):
                self.assertTrue((ROOT / path).is_file())
                self.assertTrue(selected)
                self.assertLessEqual(selected, classes)

    def test_cli_nul_paths_and_input_errors(self):
        script = str(ROOT / "tools/select_tests.py")
        with tempfile.TemporaryDirectory() as directory:
            paths = Path(directory) / "paths"

            def invoke(*extra):
                process = subprocess.run(
                    [sys.executable, script, *extra, "--files-from", str(paths)],
                    capture_output=True, text=True, encoding="utf-8",
                )
                return process.returncode, json.loads(process.stdout)

            paths.write_bytes(b"App/EnginePlayer.swift\0")
            code, selection = invoke()
            self.assertEqual(code, 0)
            self.assertFalse(selection["full"])
            code, selection = invoke("--full")
            self.assertEqual(code, 0)
            self.assertTrue(selection["full"])
            self.assertEqual(selection["only_testing"], FULL)
            paths.write_bytes(b"App/EnginePlayer.swift")  # truncated diff output
            code, selection = invoke()
            self.assertEqual(code, 1)
            self.assertFalse(selection["full"])
            self.assertTrue(selection["recommend_full"])
            self.assertEqual(selection["only_testing"], [])
            paths.write_bytes(b"App/EnginePlayer.swift\0App/Unknown.swift\0")
            code, selection = invoke()
            self.assertEqual(code, 0)
            self.assertFalse(selection["full"])
            self.assertTrue(selection["recommend_full"])
            self.assertEqual(selection["only_testing"], FULL)
            paths.write_bytes(b"\xff\0")
            code, selection = invoke()
            self.assertEqual(code, 1)
            self.assertFalse(selection["full"])
            self.assertTrue(selection["recommend_full"])
            paths.unlink()
            code, selection = invoke()
            self.assertEqual(code, 1)
            self.assertFalse(selection["full"])
            self.assertTrue(selection["recommend_full"])


if __name__ == "__main__":
    unittest.main()
