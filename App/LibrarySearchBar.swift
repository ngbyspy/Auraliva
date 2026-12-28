import SwiftUI
#if canImport(FrontAMNavigation)
import FrontAMNavigation
import UIKit
#endif

enum SearchBarPreference {
    static let key = "frontSearchBarEnabled"
}

struct LibrarySearchBar: ViewModifier {
    enum Page { case index, songs, detail }

    @Binding var query: String
    let prompt: String
    let page: Page
    @AppStorage(SearchBarPreference.key) private var useFrontSearch = false

    @ViewBuilder func body(content: Content) -> some View {
        #if canImport(FrontAMNavigation)
        if useFrontSearch {
            content.modifier(FrontLibrarySearch(query: $query, prompt: appText(prompt), page: page))
        } else {
            original(content)
        }
        #else
        original(content)
        #endif
    }

    private func original(_ content: Content) -> some View {
        content.searchable(text: $query, placement: .navigationBarDrawer(displayMode: .automatic),
                           prompt: Text(LocalizedStringKey(prompt)))
            .scrollDismissesKeyboard(.interactively)
    }
}

struct SongPickerSearch: ViewModifier {
    @Binding var query: String
    @State private var searchFocused = false
    @AppStorage(SearchBarPreference.key) private var useFrontSearch = false

    @ViewBuilder func body(content: Content) -> some View {
        #if canImport(FrontAMNavigation)
        if useFrontSearch {
            // FrontAMPages/AddPlaylistMusicView uses a persistent drawer in its sheet.
            content.navigationBarBehavior(prompt: nil, hidesNavBarOnSearch: false)
                .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always),
                            prompt: "搜索要添加的歌曲")
        } else {
            original(content)
        }
        #else
        original(content)
        #endif
    }

    private func original(_ content: Content) -> some View {
        content.searchable(text: $query, isPresented: $searchFocused, prompt: "搜索要添加的歌曲")
            .onAppear { searchFocused = true }
    }
}

#if canImport(FrontAMNavigation)
private struct FrontLibrarySearch: ViewModifier {
    @Binding var query: String
    let prompt: String
    let page: LibrarySearchBar.Page
    @Environment(\.horizontalSizeClass) private var sizeClass
    @State private var chrome = FrontAMNavigationChrome(isRoot: false, title: "", mode: .automatic)

    func body(content: Content) -> some View {
        let stacked = page == .songs || (page == .index && sizeClass == .regular)
        content.librarySearchable(text: $query, prompt: prompt, usesStackedPlacement: stacked)
            .environment(\.libraryNavigationChrome, chrome)
            .background { SearchPageAttachment(chrome: chrome).frame(width: 0, height: 0) }
    }
}

// FrontAMNavigationPage normally supplies the controller. Auraliva keeps its
// NavigationStack, so bind only to the containing page, never the topmost tab.
private struct SearchPageAttachment: UIViewControllerRepresentable {
    let chrome: FrontAMNavigationChrome

    func makeUIViewController(context: Context) -> Controller { Controller() }

    func updateUIViewController(_ controller: Controller, context: Context) {
        controller.connect(chrome)
    }

    static func dismantleUIViewController(_ controller: Controller, coordinator: ()) {
        controller.disconnect()
    }

    final class Controller: UIViewController {
        private var chrome: FrontAMNavigationChrome?
        private var restore: (() -> Void)?

        override func didMove(toParent parent: UIViewController?) {
            super.didMove(toParent: parent)
            if let chrome { connect(chrome) }
        }

        override func viewWillAppear(_ animated: Bool) {
            super.viewWillAppear(animated)
            if let chrome { connect(chrome) }
        }

        override func viewDidAppear(_ animated: Bool) {
            super.viewDidAppear(animated)
            if let chrome { connect(chrome) }
        }

        func connect(_ chrome: FrontAMNavigationChrome) {
            var page = parent
            while let current = page, !(current.parent is UINavigationController) {
                page = current.parent
            }
            if self.chrome !== chrome || chrome.controller !== page {
                disconnect()
                self.chrome = chrome
                guard let page else { return }
                let placement = page.navigationItem.preferredSearchBarPlacement
                let hides = page.navigationItem.hidesSearchBarWhenScrolling
                let definesContext = page.definesPresentationContext
                restore = { [weak page] in
                    guard let page, page.navigationItem.searchController == nil else { return }
                    page.navigationItem.preferredSearchBarPlacement = placement
                    page.navigationItem.hidesSearchBarWhenScrolling = hides
                    page.definesPresentationContext = definesContext
                }
            }
            chrome.attachSearch(to: page)
        }

        func disconnect() {
            chrome?.attachSearch(to: nil)
            chrome = nil
            restore?()
            restore = nil
        }
    }
}
#endif
