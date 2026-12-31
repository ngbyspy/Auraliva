#!/usr/bin/env python3
"""Select audited XCTest classes; emit JSON, never shell code.

Paths are repository-relative positional arguments, or a NUL-delimited file
from `git diff --name-only --no-renames -z` via --files-from. Renames must
include BOTH paths so moving a mapped file cannot hide an unknown dependency.

The selector is advisory and never submits CI. `full` is true only when
--full is passed explicitly. `recommend_full` flags changes whose impact
cannot be bounded (global configuration, FrontAM integration code, unknown
paths, or missing input); the caller MUST ask the user before running the
full suite. Documentation, licenses, packaging tools, workflows and app
resources do not select simulator tests. Test files select their own XCTest
classes. Only exact, reviewed source paths may narrow the suite. Unmapped App
paths select all units without adding UI. Mixed paths union their
requirements.

Re-audit this table when dependencies or XCTest class boundaries change.
"""

import argparse
import json
from pathlib import Path
import re
import sys


TARGET = "AuralivaTests"
UI_TARGET = "AuralivaUITests"
PLAYBACK = {"PlaybackQueueTests", "AudioPathTests", "GaplessPlaybackTests",
            "AudioSessionRatePolicyTests", "EngineSwitchContinuityTests", "TransportFaderTests",
            "InterruptionPositionTests"}
# These integration classes instantiate PlayerStore -> EnginePlayer, not just
# LibraryStore (testToggleStartsFirstAvailableTrack / upcoming queue mutations).
PLAYER_INTEGRATION = {"FolderScanTests", "FolderPlaylistTests", "LyricPlaybackTests",
                      "InterruptionResumeTests", "AppVolumeTests"}
LIBRARY = {
    "LibraryTests", "FolderScanTests", "LibraryCatalogTests",
    "PlaylistManagementTests", "FolderPlaylistTests",
    "LibraryIndexAndPersistenceTests", "PlaylistSearchCacheTests",
}
# AudioTags/Track -> album identity, search, derived groups, queue/menu models.
CATALOG = LIBRARY | {
    "ArtistTagTests", "MigrationAndLyricsTests", "SearchResultsTests",
    "BrowseAndArtworkPerformanceTests", "PlaybackQueueTests", "AudioPathTests",
}

# Explicit transitive dependencies checked against both Tests/*.swift files.
# A value is (XCTest classes, affects screenshots). No wildcard source mapping.
MAPPING = {
    "App/FrontPlayback.swift": ({"MiniAccessoryStabilityTests", "PlayerCardDragTests",
                                 "LyricPlaybackTests", "PlaybackQueueTests",
                                 "FrontLyricsTests", "TrackVersionTests", "HomeTests"}, True),
    "App/FrontLyrics.swift": ({"FrontLyricsTests"}, False),
    "App/AnimationDiagnostics.swift": ({"AnimationDiagnosticsTests", "PlayerCardRenderingTests"}, True),
    "App/AppVolume.swift": ({"AppVolumeTests", "AudioPathTests"}, True),
    "App/EnginePlayer.swift": (PLAYBACK | PLAYER_INTEGRATION, False),
    "App/TransportFader.swift": (PLAYBACK | PLAYER_INTEGRATION, False),
    "App/TransportEnvelopeDriver.swift": (PLAYBACK | PLAYER_INTEGRATION, False),
    "App/GaplessPlayback.swift": (PLAYBACK | PLAYER_INTEGRATION, False),
    "App/AudioPath.swift": (PLAYBACK | PLAYER_INTEGRATION, False),
    "App/PlayerStore.swift": (PLAYBACK | PLAYER_INTEGRATION | {"TrackVersionTests", "MiniAccessoryStabilityTests"}, False),
    "App/LibraryStore.swift": (LIBRARY | {"MusicBrainzTests", "TrackVersionTests"}, False),
    "App/TrackVersions.swift": ({"TrackVersionTests"}, False),
    "App/ReleaseMatching.swift": (LIBRARY | {"MusicBrainzTests", "TrackVersionTests", "SearchResultsTests"}, False),
    # AudioScanner also owns relativePath (PlaybackQueueTests), tags and covers.
    "App/AudioScanner.swift": (LIBRARY | {"PlaybackQueueTests", "ArtistTagTests",
                                          "M4AAudioInfoTests"}, False),
    "App/M4AAudioInfo.swift": (LIBRARY | {"PlaybackQueueTests", "ArtistTagTests",
                                          "M4AAudioInfoTests"}, False),
    "App/FLACComments.swift": (LIBRARY | {"ArtistTagTests"}, False),
    "App/LibraryCatalog.swift": (CATALOG | {"TrackVersionTests"}, False),
    # Track.swift also defines PlaybackQueue, RepeatMode and playback migration.
    "App/Track.swift": (CATALOG | {"GaplessPlaybackTests", "M4AAudioInfoTests",
                                   "TrackVersionTests"}, False),
    # AlbumGroup and SearchResults live in LibraryView, used by LibraryStore.
    # The shell also hosts the native accessory mini (MiniAccessoryStabilityTests).
    "App/LibraryView.swift": (CATALOG | {"MiniAccessoryStabilityTests", "TrackVersionTests", "AppVolumeTests"}, True),
    "App/HomeLayout.swift": ({"HomeTests", "TrackVersionTests"}, True),
    "App/HomeView.swift": ({"HomeTests", "MiniAccessoryStabilityTests", "PlaybackQueueTests"}, True),
    "App/HomeDock.swift": ({"HomeTests", "MiniAccessoryStabilityTests", "PlayerCardDragTests",
                            "AnimationDiagnosticsTests"}, True),
    "App/HomeSongs.swift": ({"HomeTests", "BrowseAndArtworkPerformanceTests"}, True),
    "App/HomeProfile.swift": ({"HomeTests"}, True),
    # Player spring, accessory mini slot and native detail navigation wiring.
    "App/PlayerCard.swift": ({"BrowseAndArtworkPerformanceTests", "PlayerCardRenderingTests",
                              "MiniAccessoryStabilityTests"}, True),
    "App/DetailZoom.swift": ({"SearchResultsTests", "PlayerCardRenderingTests"}, True),
    # LyricsLine.parse is here, alongside scrubber, swipe and palette helpers.
    "App/NowPlayingView.swift": ({
        "MigrationAndLyricsTests", "PlaybackQueueTests", "ArtworkSwipeTests",
        "ArtworkAnalysisTests", "BrowseAndArtworkPerformanceTests", "LyricPlaybackTests",
        # Hosts the player to check the native volume and route views mount at once.
        "PlayerCardRenderingTests", "FrontLyricsTests",
    }, True),
    # PlayerDismissPan decides which pans may pull the player card down.
    "App/PlayerPresentation.swift": ({"ArtworkSwipeTests", "PlayerCardDragTests"}, True),
    # The card's pull, release and open/close animation.
    "App/PlayerCardTransition.swift": ({"PlayerCardDragTests", "AnimationDiagnosticsTests"}, True),
    "App/MusicChrome.swift": ({"PlaybackQueueTests"}, True),
    # LibraryStore invalidates this cache during removal, rescans and cover edits.
    "App/ArtworkCache.swift": (LIBRARY | {"BrowseAndArtworkPerformanceTests", "ArtworkAnalysisTests"}, True),
    "App/PlaylistBrowser.swift": ({"LibraryCatalogTests", "SearchResultsTests", "PlaylistManagementTests",
                                   "TrackVersionTests"}, True),
    # These views delegate model behavior; retain the relevant model coverage.
    "App/CollectionPage.swift": (LIBRARY | {"PlaybackQueueTests", "SearchResultsTests", "TrackVersionTests"}, True),
    "App/PlaylistArtworkEditor.swift": ({"PlaylistManagementTests", "FolderPlaylistTests"}, True),
    "App/AppLanguage.swift": (LIBRARY | PLAYBACK | {"AppLanguageTests", "MusicBrainzTests", "SearchResultsTests"}, True),
    "App/LibrarySearchBar.swift": ({"LibrarySearchBarTests", "SearchResultsTests", "PlaylistSearchCacheTests"}, True),
    "App/SettingsView.swift": ({"AppLanguageTests", "AnimationDiagnosticsTests", "MusicBrainzTests",
                                "LibrarySearchBarTests", "AppVolumeTests", "HomeTests"}, True),
    "App/SourcesView.swift": ({"FolderScanTests", "FolderPlaylistTests", "MusicBrainzTests"}, True),
    "App/SearchTabReselect.swift": ({"SearchResultsTests"}, True),
    "App/ScreenshotFixture.swift": (LIBRARY | PLAYBACK, True),
    "App/AuralivaApp.swift": (LIBRARY | PLAYBACK, True),
}

ROOT = Path(__file__).resolve().parents[1]
DOC_SUFFIXES = (".md", ".markdown", ".rst")
DOC_NAMES = {"LICENSE", "COPYING", "NOTICE", "COPYRIGHT", "AUTHORS"}
RESOURCE_SUFFIXES = (".png", ".jpg", ".jpeg", ".heic", ".gif", ".pdf", ".svg",
                     ".ttf", ".otf", ".strings", ".stringsdict", ".xcstrings")
TOOLING_PATHS = {".gitignore", ".python-version", "pyproject.toml", "uv.lock"}
GLOBAL_CONFIG = {"project.yml", "project.frontam.yml"}
TEST_CLASS = re.compile(r"^\s*(?:final\s+)?class\s+([A-Za-z_]\w*)\s*:\s*XCTestCase\b",
                        re.MULTILINE)


def full_selection(reason):
    return _selection([f"-only-testing:{TARGET}"], True, reason,
                      [f"-only-testing:{UI_TARGET}"], full=True)


def _selection(only_testing=(), screenshots=False, reason="", ui_testing=(),
               full=False, recommend_full=False):
    return {"only_testing": list(only_testing), "ui_testing": list(ui_testing),
            "screenshots": screenshots, "full": full,
            "recommend_full": recommend_full, "reason": reason}


def _basename(path):
    return path.rsplit("/", 1)[-1]


def _is_docs(path):
    name = _basename(path)
    return (path.startswith("docs/") or path.endswith(DOC_SUFFIXES)
            or name in DOC_NAMES
            or name.startswith(("LICENSE.", "COPYING.", "NOTICE.", "COPYRIGHT.")))


def _is_resource(path):
    return (path.startswith("App/Assets.xcassets/")
            or "/Assets.xcassets/" in path
            or "/.lproj/" in path
            or path.startswith(("App/en.lproj/", "App/zh-Hans.lproj/"))
            or (path.startswith("App/") and path.endswith(RESOURCE_SUFFIXES)))


def _is_tooling(path):
    return path.startswith(("tools/", ".github/")) or path in TOOLING_PATHS


def _category(path):
    if _is_docs(path):
        return "docs"
    if _is_resource(path):
        return "resources"
    if _is_tooling(path):
        return "tooling"
    if path in GLOBAL_CONFIG:
        return "global-config"
    if path.startswith("Tests/"):
        return "unit-tests"
    if path.startswith("UITests/"):
        return "ui-tests"
    if path.startswith("Integration/"):
        return "integration"
    if path.startswith("App/"):
        return "app"
    return "unknown"


def _test_classes(path):
    try:
        text = (ROOT / path).read_text(encoding="utf-8")
    except (OSError, UnicodeDecodeError):
        return set()
    return set(TEST_CLASS.findall(text))


def select_tests(paths, full=False):
    if full:
        return full_selection("forced full suite (explicit --full)")
    paths = sorted(set(paths))
    if not paths:
        return _selection(reason="no changed paths available; no simulator tests selected; "
                                 "review the change before requesting full CI",
                          recommend_full=True)

    unit_classes = set()
    ui_classes = set()
    run_all_ui = False
    all_units = False
    unmapped_app = []
    config = []
    integration = []
    unknown = []
    notes = []
    categories = set()

    for path in paths:
        category = _category(path)
        categories.add(category)
        if category in ("docs", "tooling", "resources"):
            continue
        if category == "global-config":
            config.append(path)
            continue
        if category == "integration":
            integration.append(path)
            continue
        if category == "unit-tests":
            classes = _test_classes(path)
            unit_classes.update(classes)
            if not classes:
                notes.append("test file without a readable XCTestCase: " + path)
            continue
        if category == "ui-tests":
            classes = _test_classes(path)
            ui_classes.update(classes)
            if not classes:
                notes.append("UI test file without a readable XCTestCase: " + path)
            continue
        if category == "app":
            if path in MAPPING:
                tests, has_ui = MAPPING[path]
                unit_classes.update(tests)
                run_all_ui |= has_ui
            else:
                unmapped_app.append(path)
                all_units = True
            continue
        unknown.append(path)

    recommend_full = False
    if unmapped_app:
        notes.append("unmapped App paths (all units): " + ", ".join(unmapped_app))
        recommend_full = True
    if config:
        notes.append("global project configuration: " + ", ".join(config))
        recommend_full = True
    if integration:
        notes.append("FrontAM integration code: " + ", ".join(integration))
        recommend_full = True
    if unknown:
        notes.append("unknown paths: " + ", ".join(unknown))
        recommend_full = True

    if all_units:
        only_testing = [f"-only-testing:{TARGET}"]
    else:
        only_testing = [f"-only-testing:{TARGET}/{name}" for name in sorted(unit_classes)]
    if run_all_ui:
        ui_testing = [f"-only-testing:{UI_TARGET}"]
        screenshots = True
    elif ui_classes:
        ui_testing = [f"-only-testing:{UI_TARGET}/{name}" for name in sorted(ui_classes)]
        screenshots = True
    else:
        ui_testing = []
        screenshots = False

    parts = []
    if only_testing or ui_testing:
        parts.append("union of audited dependencies")
    elif categories <= {"docs", "tooling", "resources"}:
        labels = [label for key, label in (("docs", "documentation/license"),
                                           ("tooling", "tooling/workflow"),
                                           ("resources", "resources")) if key in categories]
        parts.append(" and ".join(labels) + " only")
    if notes:
        parts.extend(notes)
    if recommend_full:
        parts.append("full CI requires explicit user approval")
    if not (only_testing or ui_testing):
        parts.append("static checks and Python tool tests only; no simulator tests selected")
    return _selection(only_testing, screenshots, "; ".join(parts), ui_testing,
                      full=False, recommend_full=recommend_full)


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("paths", nargs="*")
    parser.add_argument("--files-from", type=Path, help="NUL-delimited changed paths")
    parser.add_argument("--full", action="store_true", help="force unit target and screenshots")
    args = parser.parse_args(argv)
    status = 0
    try:
        if args.full:
            selection = select_tests([], full=True)
        else:
            paths = args.paths
            if args.files_from is not None:
                data = args.files_from.read_bytes()
                if data and not data.endswith(b"\0"):
                    raise ValueError("changed-path file must be NUL terminated")
                paths += data.decode("utf-8").split("\0")[:-1] if data else []
            selection = select_tests(paths)
    except Exception as error:
        print(f"Selection failed: {error}", file=sys.stderr)
        selection = _selection(
            reason=f"selector input error: {error}; no simulator tests selected; "
                   "review the change before requesting full CI",
            recommend_full=True)
        status = 1
    print(json.dumps(selection, ensure_ascii=True))
    return status


if __name__ == "__main__":
    sys.exit(main())
