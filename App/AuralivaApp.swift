import SwiftUI

@main
struct AuralivaApp: App {
    @AppStorage(AppLanguage.key) private var language: AppLanguage = .english
    @StateObject private var library: LibraryStore
    @StateObject private var player: PlayerStore
    @Environment(\.scenePhase) private var scenePhase

    #if canImport(FrontAMPopup)
    @AppStorage("frontPlayerEnabled") private var frontPlayerEnabled = true
    #endif

    private var usesFrontPlayer: Bool {
        #if canImport(FrontAMPopup)
        if ScreenshotFixture.enabled { return ProcessInfo.processInfo.arguments.contains("-frontPlayer") }
        return frontPlayerEnabled
        #else
        return false
        #endif
    }

    init() {
        if ScreenshotFixture.enabled {
            if ProcessInfo.processInfo.arguments.contains("-resetLanguageFixture") {
                UserDefaults.standard.removeObject(forKey: AppLanguage.key)
            }
            ScreenshotFixture.install()
        }
        let library = LibraryStore()
        _library = StateObject(wrappedValue: library)
        _player = StateObject(wrappedValue: PlayerStore(library: library))
    }

    var body: some Scene {
        WindowGroup {
            LibraryView(library: library, player: player, usesFrontPlayer: usesFrontPlayer)
                #if targetEnvironment(simulator)
                .preferredColorScheme(screenshotAppearance)
                .onAppear {
                    if ScreenshotFixture.enabled { UIApplication.shared.isIdleTimerDisabled = true }
                }
                #endif
                .environment(\.locale, language.locale)
                .tint(MusicTheme.accent)
                .onAppear { library.startCatalogMigration(); library.startAlbumLookup() }
                .onChange(of: library.catalogRevision) { _, _ in player.reconcileLibrary() }
                .onChange(of: scenePhase) { _, phase in
                    #if AURALIVA_DIAGNOSTICS
                    if phase != .active { AnimationDiagnostics.shared.stop() }
                    #endif
                    if phase != .active {
                        library.remember(id: player.current?.id, position: player.position)
                        library.flushPlayHistory()
                    }
                }
        }
    }

    #if targetEnvironment(simulator)
    private var screenshotAppearance: ColorScheme? {
        guard ScreenshotFixture.enabled else { return nil }
        switch ProcessInfo.processInfo.environment["SCREENSHOT_APPEARANCE"] {
        case "Dark": return .dark
        case "Light": return .light
        default: return nil
        }
    }
    #endif
}
