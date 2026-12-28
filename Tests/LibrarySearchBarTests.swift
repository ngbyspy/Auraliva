import SwiftUI
import UIKit
import XCTest
@testable import Auraliva
#if canImport(FrontAMNavigation)
import FrontAMNavigation

@MainActor
final class LibrarySearchBarTests: XCTestCase {
    func testSearchBindsBeforeOrAfterMountAndLeavesTheNextOwnerAlone() throws {
        for bindFirst in [true, false] {
            let page = UIViewController()
            page.navigationItem.title = "Page title"
            page.navigationItem.largeTitleDisplayMode = .always
            let chrome = FrontAMNavigationChrome(isRoot: false, title: "", mode: .automatic)
            var query = "First"
            let text = Binding(get: { query }, set: { query = $0 })
            if bindFirst { chrome.setSearch(text, prompt: "Filter", usesStackedPlacement: true) }
            chrome.attachSearch(to: page)
            if !bindFirst { chrome.setSearch(text, prompt: "Filter", usesStackedPlacement: true) }
            let search = try XCTUnwrap(page.navigationItem.searchController)
            XCTAssertTrue(search.searchResultsUpdater === chrome)
            XCTAssertTrue(page.navigationItem.hidesSearchBarWhenScrolling)
            XCTAssertEqual(page.navigationItem.preferredSearchBarPlacement, .stacked)
            XCTAssertEqual(page.navigationItem.title, "Page title")
            XCTAssertEqual(page.navigationItem.largeTitleDisplayMode, .always)
            XCTAssertEqual(search.searchBar.text, "First")
            XCTAssertEqual(search.searchBar.placeholder, "Filter")
            search.searchBar.text = "Second"
            chrome.updateSearchResults(for: search)
            XCTAssertEqual(query, "Second")
            chrome.attachSearch(to: nil)
            XCTAssertNil(page.navigationItem.searchController)
            chrome.attachSearch(to: page)
            XCTAssertTrue(page.navigationItem.searchController === search)
            let replacement = UISearchController(searchResultsController: nil)
            page.navigationItem.searchController = replacement
            chrome.setSearch(nil, prompt: "")
            chrome.attachSearch(to: nil)
            XCTAssertTrue(page.navigationItem.searchController === replacement)
        }
    }
}
#endif
