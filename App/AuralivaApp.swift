import SwiftUI

@main
struct AuralivaApp: App {
    @StateObject private var library: LibraryStore
    @StateObject private var player: PlayerStore
    @Environment(\.scenePhase) private var scenePhase

    init() {
        if ScreenshotFixture.enabled { ScreenshotFixture.install() }
        let library = LibraryStore()
        _library = StateObject(wrappedValue: library)
        _player = StateObject(wrappedValue: PlayerStore(library: library))
    }

    var body: some Scene {
        WindowGroup {
            LibraryView(library: library, player: player)
                .tint(MusicTheme.accent)
                .onAppear { library.startCatalogMigration(); library.startAlbumLookup() }
                .onChange(of: library.tracks) { _, _ in player.reconcileLibrary() }
                .onChange(of: scenePhase) { _, phase in
                    #if AURALIVA_DIAGNOSTICS
                    if phase != .active { AnimationDiagnostics.shared.stop() }
                    #endif
                    if phase != .active { library.remember(id: player.current?.id, position: player.position) }
                }
        }
    }
}
